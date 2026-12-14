#!/bin/bash
# C (backends): three backends, each an nginx in its own network namespace and its own cgroup
# with one core and a CPU quota, plus one xdp_lb_agent per backend that reports that cgroup.
# Backend i is 192.168.20i.2. Run on C as root; it first removes the real_cpu setup and the
# backends of the old suite, which use the same names.
set -eu
source "$(dirname "$0")/../env.sh"
CORES=(5 6 7)      # backend i runs on core CORES[i-1]
AGENT_CORE=4       # the agents run outside the backends, so their CPU is not counted
make -C $REPO xdp_lb_agent

[ -f /run/real_cpu-nginx.pid ] && kill $(cat /run/real_cpu-nginx.pid) || true
pkill -f "^$REPO/xdp_lb_agent" || true
ip addr del $VIP/32 dev lo 2>/dev/null || true
nft delete table inet perf_guard 2>/dev/null || true
for i in 1 2 3; do
    systemctl stop backend$i.scope 2>/dev/null || true
    ip netns del server_$i 2>/dev/null || true
    ip link del vh$i 2>/dev/null || true
done

# C forwards between the lab network and the namespaces. Redirects are off, so for nft-rr and
# ipt-rr the replies keep going back through B instead of being told to go straight to A.
modprobe ipip                      # every new namespace gets a tunl0 that removes the IPIP header
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0 net.ipv4.conf.$C_IFACE.rp_filter=0
sysctl -qw net.ipv4.conf.all.accept_redirects=0 net.ipv4.conf.$C_IFACE.accept_redirects=0
mkdir -p /var/www/cgroup
head -c 1024 /dev/urandom > /var/www/cgroup/1k

for i in 1 2 3; do
    ip netns add server_$i
    ip link add vh$i type veth peer name vn$i netns server_$i
    ip addr add 192.168.20$i.1/30 dev vh$i
    ip link set vh$i up
    ip -n server_$i link set lo up
    ip -n server_$i addr add $VIP/32 dev lo
    ip -n server_$i addr add 192.168.20$i.2/30 dev vn$i
    ip -n server_$i link set vn$i up
    ip -n server_$i route add default via 192.168.20$i.1
    ip -n server_$i link set tunl0 up
    ip netns exec server_$i sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.tunl0.rp_filter=0

    # Users get /1k on the VIP (through a load balancer) or on 192.168.20i.2 (directly).
    # Port 8081 has its own queue, so the counters can be read even when port 8080 is overloaded.
    cat > /etc/nginx/cgroup-backend$i.conf <<NGINX
worker_processes 1;
pid /run/cgroup-backend$i.pid;
error_log /var/log/cgroup-backend$i.err;
events { worker_connections 8192; }
http {
    access_log off;
    keepalive_requests 100;    # a user connection ends after 100 requests, then the LB picks again
    server {
        listen $VIP:$PORT backlog=8192;
        listen 192.168.20$i.2:$PORT backlog=8192;
        root /var/www/cgroup;
    }
    server {
        listen 192.168.20$i.2:8081;
        location = /status { stub_status; }
    }
}
NGINX
    # 40% = 1 part. The tests change CPUQuota; a 10 ms period makes a throttled nginx stop
    # often for a short time instead of seldom for a long time.
    systemd-run --quiet --scope --unit backend$i -p AllowedCPUs=${CORES[i-1]} -p CPUQuota=40% -p CPUQuotaPeriodSec=10ms \
        nsenter --net=/var/run/netns/server_$i nginx -c /etc/nginx/cgroup-backend$i.conf < /dev/null
    setsid taskset -c $AGENT_CORE nsenter --net=/var/run/netns/server_$i \
        $REPO/xdp_lb_agent 192.168.20$i.2 /sys/fs/cgroup/system.slice/backend$i.scope \
        > /var/log/cgroup-agent$i.log 2>&1 < /dev/null &
done
