#!/bin/bash
# Run once on B (load balancer) as root: xdp_lb with one VIP in awfd mode whose only backend
# is the whole of C, and xdp_lb_awfd logging every round to /var/log/xdp_lb_awfd.log.
set -eu
HERE=$(realpath $(dirname $0))
source $HERE/../env.sh
cd $REPO
make xdp_lb.o xdp_lb_userspace xdp_lb_awfd

# remove the load balancers of the cgroup suite
pkill -x xdp_lb_awfd || true
ipvsadm -C 2>/dev/null || true
nft delete table ip perf_lb 2>/dev/null || true
iptables-legacy -t nat -D PREROUTING -j PERF_LB 2>/dev/null || true
for pid in /run/perf-lb-nginx.pid /run/perf-lb-haproxy.pid; do
    [ -f $pid ] && kill $(cat $pid) || true
done

rm -rf /sys/fs/bpf/xdp_lb_test
mkdir -p /sys/fs/bpf/xdp_lb_test/maps
bpftool prog load xdp_lb.o /sys/fs/bpf/xdp_lb_test/prog type xdp pinmaps /sys/fs/bpf/xdp_lb_test/maps
bpftool net attach xdpdrv pinned /sys/fs/bpf/xdp_lb_test/prog dev $B_IFACE overwrite
./xdp_lb_userspace load $HERE/real_cpu.sql
./xdp_lb_userspace apply

sysctl -qw net.ipv4.ip_forward=1    # bpf_fib_lookup needs forwarding on and C in the neighbour table
ip route get $C_IP | grep -q "dev $B_IFACE" || { echo "the route to C does not use $B_IFACE"; exit 1; }
ping -c 1 -W 1 $C_IP > /dev/null

setsid ./xdp_lb_awfd -v > /var/log/xdp_lb_awfd.log 2>&1 < /dev/null &
