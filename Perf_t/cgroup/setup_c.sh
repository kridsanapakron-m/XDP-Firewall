#!/bin/bash
# Run once on C as root. Backend i = nginx at 192.168.20i.2 in network namespace server_i and
# in cgroup backend$i.scope, pinned to one core. Each has an xdp_lb_agent that reports its cgroup.
set -eu
source $(dirname $0)/../env.sh
CORES=(5 6 7)
AGENT_CORE=4    # outside the backends, so the agents' CPU is not counted as backend work
make -C $REPO xdp_lb_agent

# remove the real_cpu setup, the old suite's firewall table and any backends from before
[ -f /run/real_cpu-nginx.pid ] && kill $(cat /run/real_cpu-nginx.pid) || true
pkill -f "^$REPO/xdp_lb_agent" || true
ip addr del $VIP/32 dev lo 2>/dev/null || true
nft delete table inet perf_guard 2>/dev/null || true
for i in 1 2 3; do
    systemctl stop backend$i.scope 2>/dev/null || true
    ip netns del server_$i 2>/dev/null || true
    ip link del vh$i 2>/dev/null || true
done

modprobe ipip    # every new namespace gets a tunl0 that removes the IPIP header
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0 net.ipv4.conf.$C_IFACE.rp_filter=0
# without redirects, the NAT replies of nft-rr and ipt-rr keep going back through B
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
    ip -n server_$i link set tunl0 up
    ip -n server_$i route add default via 192.168.20$i.1
    ip netns exec server_$i sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.tunl0.rp_filter=0

    # /status is on its own port so it still answers when port 8080 is overloaded
    cat > /etc/nginx/cgroup-backend$i.conf <<EOF
worker_processes 1;
pid /run/cgroup-backend$i.pid;
error_log /var/log/cgroup-backend$i.err;
events { worker_connections 8192; }
http {
    access_log off;
    keepalive_requests 100;    # then the client reconnects and the LB picks a backend again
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
EOF
    # 40% of a core = 1 part; a 10 ms period makes throttling short and frequent
    systemd-run --quiet --scope --unit backend$i -p AllowedCPUs=${CORES[i-1]} -p CPUQuota=40% -p CPUQuotaPeriodSec=10ms \
        nsenter --net=/var/run/netns/server_$i nginx -c /etc/nginx/cgroup-backend$i.conf < /dev/null
    setsid taskset -c $AGENT_CORE nsenter --net=/var/run/netns/server_$i \
        $REPO/xdp_lb_agent 192.168.20$i.2 /sys/fs/cgroup/system.slice/backend$i.scope \
        > /var/log/cgroup-agent$i.log 2>&1 < /dev/null &
done
