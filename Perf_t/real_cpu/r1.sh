#!/bin/bash
# R1: does the U that awfd gets from the agent match the CPU that C really uses?
# Run on A after the setup, about 12 minutes.
set -eu
HERE=$(dirname $0)
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$DAY/r1; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
REPS=3
TIME=40

wrk2 -t 4 -c 128 -d 30s -R 1000000 $URL > $OUT/max.txt
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/max.txt)
echo "C serves at most $MAX req/s"

for rep in $(seq $REPS); do
    for pct in 0 25 50 75 100; do
        ssh $B $REPO/Perf_t/check_b.sh
        name=$OUT/$pct-r$rep
        wrk2 -t 4 -c 128 -d ${TIME}s -R $((MAX * pct / 100 + 1)) --latency $URL > $name-wrk2.txt &
        sleep $((TIME / 4))
        # the middle half of the run, read on B and C at the same time
        ssh $C LC_ALL=C mpstat -P ALL 1 $((TIME / 2)) > $name-mpstat.txt &
        ssh $B timeout $((TIME / 2)) tail -n 0 -f /var/log/xdp_lb_awfd.log > $name-awfd.txt || true
        wait
        agent=$(awk '{sub("U=", "", $3); sum += $3} END {printf "%.1f", sum / NR / 10}' $name-awfd.txt)
        average=$(awk '$1 == "Average:" && $2 == "all" {printf "%.1f", 100 - $NF}' $name-mpstat.txt)
        busiest=$(awk '$1 == "Average:" && $2 ~ /^[0-9]+$/ && 100 - $NF > max {max = 100 - $NF} END {printf "%.1f", max}' $name-mpstat.txt)
        echo "$pct% r$rep: agent U $agent% | mpstat average $average% | busiest core $busiest%"
    done
done
