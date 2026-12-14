#!/bin/bash
# R1: does the U that xdp_lb_awfd gets from the agent match the CPU that C really uses?
# Run on A as root after setup_a/b/c.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$(date +%F)/r1; mkdir -p $OUT
URL=http://$VIP:$PORT/ok

# The most C can serve: ask for far more than it can take.
wrk2 -t 4 -c 128 -d 30s -R 1000000 $URL > $OUT/max.txt
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/max.txt)
echo "C serves at most $MAX req/s"

for rep in 1 2 3; do
    for pct in 0 25 50 75 100; do
        name=$OUT/$pct-r$rep
        # 40 s of load; both readings cover seconds 10 to 30, after the load has settled.
        wrk2 -t 4 -c 128 -d 40s -R $((MAX * pct / 100 + 1)) --latency $URL > $name-wrk2.txt &
        sleep 10
        ssh $C LC_ALL=C mpstat -P ALL 1 20 > $name-mpstat.txt &
        ssh $B timeout 20 tail -n 0 -f /var/log/xdp_lb_awfd.log > $name-awfd.txt || true
        wait
        printf "%3s%% r%s: agent U %s | mpstat average %s | busiest core %s\n" $pct $rep \
            $(awk '{sub("U=", "", $3); sum += $3} END {printf "%.1f%%", sum / NR / 10}' $name-awfd.txt) \
            $(awk '$1 == "Average:" && $2 == "all" {printf "%.1f%%", 100 - $NF}' $name-mpstat.txt) \
            $(awk '$1 == "Average:" && $2 ~ /^[0-9]+$/ && 100 - $NF > max {max = 100 - $NF} END {printf "%.1f%%", max}' $name-mpstat.txt)
    done
done
