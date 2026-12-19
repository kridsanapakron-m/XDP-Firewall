#!/bin/bash
# Run once on B as root, before the setup of either suite: attach xdp_lb to the lab card.
# The X540 resets when it goes from no XDP to XDP or back, so nothing after this detaches it.
set -eu
source $(dirname $0)/env.sh
PIN=/sys/fs/bpf/xdp_lb_test
type bpftool ipvsadm nft iptables-legacy nginx haproxy mpstat python3 > /dev/null
cd $REPO
make xdp_lb.o xdp_lb_userspace xdp_lb_awfd

rm -rf $PIN
mkdir -p $PIN/maps
bpftool prog load xdp_lb.o $PIN/prog type xdp pinmaps $PIN/maps
bpftool net attach xdpdrv pinned $PIN/prog dev $B_IFACE overwrite    # replaces an attached one without a reset

ping -c 1 -w 30 $C_IP > /dev/null    # the link is down for some seconds after a reset
cat /sys/class/net/$B_IFACE/carrier_changes > /run/xdp_lb_carrier_changes
