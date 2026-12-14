#!/bin/bash
# Run once on B (load balancer) as root. xdp_lb stays attached for every variant;
# lb.sh only gives it the VIP or not, so the X540 resets just once.
set -eu
HERE=$(realpath $(dirname $0))
source $HERE/../env.sh
cd $REPO
make xdp_lb.o xdp_lb_userspace xdp_lb_awfd

rm -rf /sys/fs/bpf/xdp_lb_test
mkdir -p /sys/fs/bpf/xdp_lb_test/maps
bpftool prog load xdp_lb.o /sys/fs/bpf/xdp_lb_test/prog type xdp pinmaps /sys/fs/bpf/xdp_lb_test/maps
bpftool net attach xdpdrv pinned /sys/fs/bpf/xdp_lb_test/prog dev $B_IFACE overwrite

ip addr replace $VIP/32 dev lo    # IPVS and the proxies need the VIP as a local address
ip route replace 192.168.200.0/22 via $C_IP dev $B_IFACE
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.$B_IFACE.send_redirects=0
ping -c 1 -W 1 $C_IP > /dev/null    # bpf_fib_lookup needs C in the neighbour table

$HERE/lb.sh xdp-hash
