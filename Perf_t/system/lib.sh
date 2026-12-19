# Helpers for s1-s3, which run on A with the backends of the cgroup setup.
source $(dirname "${BASH_SOURCE[0]}")/../cgroup/lib.sh
RESULTS=$HERE/../results/system/$DAY
B_SH=$REPO/Perf_t/system/b.sh

# pktgen PPS SECONDS [PORTS] [VIPS]: 64-byte UDP packets from 250 addresses x PORTS ports,
# in turn to VIPS addresses from 10.100.0.1 (without VIPS: to the VIP). Prints the packets sent.
pktgen() {
    local thread line first=$VIP last=$VIP
    local mac=$(ip neigh show $B_IP dev $A_IFACE | awk '{print $3}')
    [ -z "${4:-}" ] || { first=10.100.0.1 last=10.100.$(($4 / 256)).$(($4 % 256)); }
    for thread in 0 1; do
        echo rem_device_all > /proc/net/pktgen/kpktgend_$thread
        echo add_device $A_IFACE@$thread > /proc/net/pktgen/kpktgend_$thread
        for line in "count 0" "pkt_size 60" "ratep $(($1 / 2))" "dst_mac $mac" "dst_min $first" "dst_max $last" \
            "src_min 10.200.$thread.1" "src_max 10.200.$thread.125" "udp_dst_min $PORT" "udp_dst_max $PORT" \
            "udp_src_min 1024" "udp_src_max $((1024 + ${3:-4}))"; do
            echo $line > /proc/net/pktgen/$A_IFACE@$thread
        done
    done
    echo start > /proc/net/pktgen/pgctrl &
    sleep $2
    echo stop > /proc/net/pktgen/pgctrl
    wait $!
    awk '/pkts-sofar/ {sent += $2} END {print sent}' /proc/net/pktgen/$A_IFACE@[01]
}

# C drops the UDP packets as they arrive: its card cannot keep up, and only B is measured
sink_on() {
    ssh $C "nft delete table netdev sink 2> /dev/null; nft 'table netdev sink { chain in {
        type filter hook ingress device $C_IFACE priority 0; ip protocol ipip drop; udp dport $PORT drop; }; }'"
}

clean_up() {
    ssh $B $B_SH normal
    ssh $C "nft delete table netdev sink 2> /dev/null; pkill -f '^iperf -s'" || true
}
