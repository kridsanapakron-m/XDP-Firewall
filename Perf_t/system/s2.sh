#!/bin/bash
# S2: what does each load balancer cost web users (waiting time) and B (CPU)?
# Run on A after the cgroup setup, about 1 hour.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/s2; mkdir -p $OUT
VARIANTS="direct xdp-hash ipvs-rr nft-rr ipt-rr nginx-lc haproxy-lc"
REPS=3
TIME=30
ALL=$(ssh $B nproc)

# run NAME COMMAND...: the command on A, with B's CPU measured meanwhile
run() {
    local name=$OUT/$variant-$1-r$rep; shift
    ssh $B "$REPO/Perf_t/check_b.sh && $B_SH measure $TIME $ALL" > $name-b.txt &
    local measure=$!
    sleep 2
    "$@" > $name.txt
    wait $measure
    sleep 3
}

trap clean_up EXIT
set_quota 100 100 100
ssh $B $B_SH cores $ALL 3600000
ssh $C "for i in 1 2 3; do nsenter --net=/run/netns/server_\$i iperf -s -D > /dev/null 2>&1 < /dev/null; done"

for rep in $(seq $REPS); do
    for variant in $VARIANTS; do
        echo "== $variant r$rep"
        if [ $variant = direct ]; then
            run one wrk -t 1 -c 1 -d ${TIME}s --latency http://192.168.201.2:$PORT/1k
            continue
        fi
        use_lb $variant
        ssh $B $REPO/Perf_t/cgroup/clear_conn_map.sh
        run one wrk -t 1 -c 1 -d ${TIME}s --latency $URL                      # one request at a time
        run keep wrk2 -t 4 -c 128 -d ${TIME}s -R 30000 --latency $URL          # 100 requests per connection
        run close wrk2 -t 4 -c 128 -d ${TIME}s -R 5000 --latency -H "Connection: close" $URL
        run most wrk2 -t 4 -c 128 -d ${TIME}s -R 1000000 -H "Connection: close" $URL
        LB_ENV="PORT=5001" use_lb $variant
        run big iperf -c $VIP -p 5001 -P 16 -t $TIME -f m
    done
done
python3 $(dirname $0)/report.py $RESULTS
