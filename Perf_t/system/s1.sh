#!/bin/bash
# S1: the most packets per second that each load balancer forwards while losing at most 0.1% in B,
# on 1, 2 and 4 cores of B. At 3.6 GHz xdp_lb is faster than the 1 Gbps link; 800 MHz shows where
# it really stops. Run on A after the cgroup setup, about 3.5 hours.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/s1; mkdir -p $OUT
SPEEDS="3600000 800000"
CORES="1 2 4"
VARIANTS="xdp-hash ipvs-rr nft-rr ipt-rr nginx-lc"
MAX=1100    # kpps, about what A can send
TIME=15
CONFIRM=60

# round KPPS SECONDS: true if at most 0.1% of the packets were lost
round() {
    ssh $B "$REPO/Perf_t/check_b.sh && $B_SH measure $2 $cores" > $OUT/b.txt &
    local measure=$!
    ping -c 1 $C_IP > /dev/null    # or the switch forgets where C is and floods every port
    sleep 2
    sent=$(pktgen $(($1 * 1000)) $2)
    wait $measure || exit 1
    read rx tx dropped busy busiest cycles < $OUT/b.txt
    lost=$((sent > tx ? sent - tx : 0))
    before=$((sent > rx + dropped ? sent - rx - dropped : 0))
    echo "$((speed / 1000)) $cores $variant $1 $2 $((sent / $2)) $(bc <<< "scale=3; 100 * $lost / $sent")" \
        "$before $dropped $busiest $((cycles * $2 / (tx + 1)))" | tee -a $OUT/rounds.txt
    [ $((lost * 1000)) -le $sent ]
}

modprobe pktgen
ping -c 1 $B_IP > /dev/null
trap clean_up EXIT
sink_on
echo "mhz cores lb kpps seconds sent_pps loss% lost_before_B dropped_by_card busiest_core% cycles/packet" | tee $OUT/rounds.txt
echo "mhz cores lb max_kpps busiest_core%" > $OUT/capacity.txt

for speed in $SPEEDS; do
    for cores in $CORES; do
        for variant in $VARIANTS; do
            LB_ENV="PROTO=udp CORES=$cores" use_lb $variant
            ssh $B $B_SH cores $cores $speed

            # double the load until packets are lost, then halve the gap until it is below 5%
            good=0 bad=$((MAX + 1)) kpps=100
            while [ $((bad - good)) -gt $((bad / 20 + 1)) ]; do
                if round $kpps $TIME; then good=$kpps; else bad=$kpps; fi
                if [ $good -gt 0 ] && [ $((good * 2)) -lt $bad ]; then kpps=$((good * 2))
                elif [ $bad -gt $MAX ]; then kpps=$MAX
                else kpps=$(((good + bad) / 2)); fi
            done
            # the answer has to hold for three long rounds in a row
            until [ $good = 0 ] || { round $good $CONFIRM && round $good $CONFIRM && round $good $CONFIRM; }; do
                good=$((good * 95 / 100))
            done
            echo "$((speed / 1000)) $cores $variant $good $busiest" >> $OUT/capacity.txt
            echo "== $variant on $cores cores at $((speed / 1000)) MHz: $good kpps, busiest core $busiest%"
        done
    done
done
column -t $OUT/capacity.txt
