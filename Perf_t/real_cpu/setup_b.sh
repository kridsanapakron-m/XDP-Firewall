#!/bin/bash
# Run once on B (load balancer) as root, after ../attach_b.sh: one VIP in awfd mode whose only
# backend is the whole of C, and xdp_lb_awfd logging every round to /var/log/xdp_lb_awfd.log.
set -eu
HERE=$(realpath $(dirname $0))
source $HERE/../env.sh
cd $REPO

# remove the load balancers of the cgroup suite
pkill -x xdp_lb_awfd || true
ipvsadm -C 2>/dev/null || true
nft delete table ip perf_lb 2>/dev/null || true
iptables-legacy -t nat -D PREROUTING -j PERF_LB 2>/dev/null || true
for pid in /run/perf-lb-nginx.pid /run/perf-lb-haproxy.pid; do
    [ -f $pid ] && kill $(cat $pid) || true
done

./xdp_lb_userspace load $HERE/real_cpu.sql
./xdp_lb_userspace apply

sysctl -qw net.ipv4.ip_forward=1    # bpf_fib_lookup needs forwarding on and C in the neighbour table
$HERE/../check_b.sh
ping -c 1 -W 1 $C_IP > /dev/null

setsid ./xdp_lb_awfd -v > /var/log/xdp_lb_awfd.log 2>&1 < /dev/null &
