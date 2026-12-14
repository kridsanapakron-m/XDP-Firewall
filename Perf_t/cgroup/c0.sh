#!/bin/bash
# C0: how many requests per second can the three backends serve together when nothing stands
# in the way? A loads every backend directly, as fast as it answers, in each scenario.
# The other tests take their load levels from this. Run on A as root after setup_a/b/c.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/cgroup/$(date +%F)/c0; mkdir -p $OUT
REPS=3
SCENARIOS="1-1-1 1-1-0.5 1-0.5-0.5 1-0.5-0.25"
declare -A QUOTAS=([1-1-1]="40 40 40" [1-1-0.5]="40 40 20" [1-0.5-0.5]="40 20 20" [1-0.5-0.25]="40 20 10")

ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true
for scenario in $SCENARIOS; do
    quota=(${QUOTAS[$scenario]})
    for i in 1 2 3; do ssh $C systemctl set-property --runtime backend$i.scope CPUQuota=${quota[i-1]}%; done
    for rep in $(seq $REPS); do
        for i in 1 2 3; do
            wrk2 -t 1 -c 32 -d 30s -R 1000000 http://192.168.20$i.2:$PORT/1k > $OUT/$scenario-r$rep-b$i.txt &
        done
        wait
        echo "$scenario r$rep: $(awk '/^Requests\/sec/ {n[++k] = $2; sum += $2} END {printf "%d + %d + %d = %d req/s", n[1], n[2], n[3], sum}' $OUT/$scenario-r$rep-b?.txt)"
        sleep 5
    done | tee $OUT/$scenario.txt
done

# C0 of each scenario: the median of its reps.
for scenario in $SCENARIOS; do
    echo "$scenario $(awk '{print $(NF - 1)}' $OUT/$scenario.txt | sort -n | sed -n "$(( (REPS + 1) / 2 ))p")"
done | tee $OUT/capacity.txt
cp $OUT/capacity.txt $HERE/../results/cgroup/capacity.txt
