#!/bin/bash
# C0: how many req/s do the three backends serve together, with no load balancer in the way?
# The other tests load the backends at a % of this. Run on A, about 7 minutes.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/$(date +%F)/c0; mkdir -p $OUT
REPS=3
TIME=30

ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true
for scenario in $SCENARIOS; do
    set_quota ${QUOTAS[$scenario]}
    for rep in $(seq $REPS); do
        for i in 1 2 3; do
            wrk2 -t 1 -c 32 -d ${TIME}s -R 1000000 http://192.168.20$i.2:$PORT/1k > $OUT/$scenario-r$rep-b$i.txt &
        done
        wait
        echo "$scenario r$rep: $(awk '/^Requests\/sec/ {printf "%d ", $2; sum += $2} END {printf "= %d\n", sum}' $OUT/$scenario-r$rep-b?.txt)"
        sleep 5
    done | tee $OUT/$scenario.txt
done

# C0 of a scenario is the median of its reps
for scenario in $SCENARIOS; do
    echo "$scenario $(awk '{print $NF}' $OUT/$scenario.txt | sort -n | sed -n "$(((REPS + 1) / 2))p")"
done | tee $OUT/capacity.txt
cp $OUT/capacity.txt $RESULTS/capacity.txt
