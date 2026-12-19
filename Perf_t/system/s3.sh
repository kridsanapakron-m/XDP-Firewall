#!/bin/bash
# S3: how long does B take to pick a backend for one packet, with more and more VIPs,
# and with each feature of xdp_lb? Run on A after the cgroup setup, about 30 minutes.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/s3; mkdir -p $OUT
REPS=3
TIME=20
NEW=60000    # source ports: nearly every packet is a new connection

# run NAME LB COMMAND...: the command on A, with B's code timed in the middle of it
run() {
    local name=$1 lb=$2; shift 2
    ssh $B $REPO/Perf_t/check_b.sh
    ping -c 1 $C_IP > /dev/null    # or the switch forgets where C is and floods every port
    "$@" > $OUT/a.txt 2>&1 &
    sleep 5
    echo "$name $lb $(ssh $B $B_SH time $((TIME - 10)) $lb)" | tee -a $OUT/times.txt
    wait
}

modprobe pktgen
ping -c 1 $B_IP > /dev/null
trap clean_up EXIT
sink_on
ssh $B $B_SH cores $(ssh $B nproc) 3600000
echo "what lb calls ns sent_on%" | tee $OUT/times.txt

for rep in $(seq $REPS); do
    for vips in 1 10 100 1000; do
        for lb in xdp nft ipt; do
            ssh $B $B_SH vips $vips $lb
            run $vips-vips $lb pktgen 10000 $TIME $NEW $vips    # slow enough for the conntrack table
        done
    done

    export LB_ENV="PROTO=udp"
    use_lb nft-rr
    run not-ours xdp pktgen 100000 $TIME    # what the other load balancers pay for xdp_lb being attached
    for variant in xdp-hash xdp-awfd; do
        use_lb $variant
        run ${variant#xdp-}-known xdp pktgen 100000 $TIME
        run ${variant#xdp-}-new xdp pktgen 100000 $TIME $NEW
    done
    # datagrams of 2900 bytes leave A in two fragments
    use_lb xdp-hash
    run fragments-off xdp iperf -u -c $VIP -p $PORT -l 2900 -b 200M -t $TIME
    LB_ENV="PROTO=udp XDP_SQL=conf/fragment.sql" use_lb xdp-hash
    run fragments-on xdp iperf -u -c $VIP -p $PORT -l 2900 -b 200M -t $TIME
    run known-fragments-on xdp pktgen 100000 $TIME
    # 1500-byte packets that may not be fragmented are too big once IPIP is added: xdp_lb answers with ICMP
    LB_ENV="PROTO=udp XDP_SQL=conf/pmtu.sql" use_lb xdp-hash
    ip route replace $VIP/32 dev $A_IFACE mtu lock 1500    # keep sending them after the ICMP
    run too-big xdp timeout $TIME hping3 -q --udp -y -d 1472 -i u200 -p $PORT $VIP
    ip route replace $VIP/32 dev $A_IFACE mtu lock 1480    # as in setup_a.sh
done
python3 $(dirname $0)/report.py $RESULTS
