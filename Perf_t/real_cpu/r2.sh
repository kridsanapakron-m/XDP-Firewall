#!/bin/bash
# R2: the load jumps from 20% to 80% for 20 s. How long does awfd's smoothed U (Us) take to follow?
# Run on A after r1 (it uses r1's max.txt), about 3 minutes.
set -eu
HERE=$(dirname $0)
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$DAY/r2; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/../r1/max.txt)
REPS=3
TIME=20

for rep in $(seq $REPS); do
    ssh $B $REPO/Perf_t/check_b.sh
    name=$OUT/r$rep
    ssh $B timeout $((3 * TIME + 2)) tail -n 0 -f /var/log/xdp_lb_awfd.log |
        while read -r line; do echo "$(date +%s.%N) $line"; done > $name-awfd.txt &
    wrk2 -t 2 -c 64 -d $((3 * TIME))s -R $((MAX * 20 / 100)) $URL > $name-base.txt &
    sleep $TIME
    up=$(date +%s.%N)
    wrk2 -t 2 -c 64 -d ${TIME}s -R $((MAX * 60 / 100)) $URL > $name-step.txt
    down=$(date +%s.%N)
    echo "$up $down" > $name-steps.txt
    wait

    # Us is "low" and "high" in the 5 s before each step; a step is seen once Us has moved 90% of the way
    awk -v rep=$rep -v up=$up -v down=$down '
        { t = $1; sub("Us=", "", $5); us = $5 / 10 }
        NR == FNR {
            if (t > up - 5 && t < up) { low += us; nlow++ }
            if (t > down - 5 && t < down) { high += us; nhigh++ }
            next
        }
        FNR == 1 { low /= nlow; high /= nhigh; gap = 0.9 * (high - low) }
        t > up && !rise && us >= low + gap { rise = t - up }
        t > down && !fall && us <= high - gap { fall = t - down }
        END { printf "r%d: Us %.0f%% -> %.0f%%, the rise was seen after %.1f s, the fall after %.1f s\n", rep, low, high, rise, fall }
    ' $name-awfd.txt $name-awfd.txt
done
