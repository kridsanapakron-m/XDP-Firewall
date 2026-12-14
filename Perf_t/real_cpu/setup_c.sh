#!/bin/bash
# C (backend): the whole machine becomes one backend. nginx uses every core, the kernel
# removes the IPIP header, and xdp_lb_agent reports the CPU of the whole machine. Run on C as root.
set -eu
source "$(dirname "$0")/../env.sh"
make -C $REPO xdp_lb_agent

# The kernel's ipip module unwraps packets sent to C's own address (xdp_lb_deencap would
# also unwrap the traffic of the netns backends of the old suite).
modprobe ipip
ip link set tunl0 up
ip addr replace $VIP/32 dev lo
sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.tunl0.rp_filter=0 net.ipv4.conf.$C_IFACE.rp_filter=0
sysctl -qw net.ipv4.conf.all.arp_ignore=1 net.ipv4.conf.all.arp_announce=2    # only B answers ARP for the VIP

cat > /etc/nginx/real_cpu.conf <<NGINX
worker_processes auto;
pid /run/real_cpu-nginx.pid;
events { worker_connections 8192; }
http {
    access_log off;
    server {
        listen $VIP:$PORT reuseport backlog=8192;
        location = /ok { return 200 "ok\n"; }
    }
}
NGINX
[ -f /run/real_cpu-nginx.pid ] && kill $(cat /run/real_cpu-nginx.pid) && sleep 1 || true
nginx -c /etc/nginx/real_cpu.conf

pkill -f "^$REPO/xdp_lb_agent $C_IP" || true
setsid $REPO/xdp_lb_agent $C_IP /sys/fs/cgroup > /var/log/real_cpu-agent.log 2>&1 < /dev/null &
