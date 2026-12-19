#!/bin/bash
# Run on B before every round: is everything still as attach_b.sh and the setup left it?
# usage: check_b.sh [BACKEND_IP...]
source $(dirname $0)/env.sh

fail() {
    echo "B is not ready: $1" >&2
    exit 1
}

[ "$(cat /sys/class/net/$B_IFACE/carrier_changes)" = "$(cat /run/xdp_lb_carrier_changes)" ] ||
    fail "the link of $B_IFACE went down after attach_b.sh"
pinned=$(bpftool prog show pinned /sys/fs/bpf/xdp_lb_test/prog | head -1 | cut -d : -f 1)
ip link show $B_IFACE | grep -q "prog/xdp id ${pinned:-none} " || fail "xdp_lb is not attached to $B_IFACE"
ip -o addr | grep -q " $VIP/32 " || fail "the VIP is gone"
for ip in $C_IP "$@"; do
    ip route get $ip | grep -q "dev $B_IFACE " || fail "the route to $ip does not use $B_IFACE"
done
