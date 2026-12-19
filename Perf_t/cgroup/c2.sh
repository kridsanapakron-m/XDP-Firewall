#!/bin/bash
# C2: backend 3 drops to half its CPU for the middle 30 s of a 90 s run.
# Which load balancers move work away from it? Run on A after c0, about 15 minutes per rep.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/$DAY/c2
REPS=3
TIME=30
capacity=$(c0 1-1-0.5)
rate=$((capacity * 70 / 100))

for rep in $(seq $REPS); do
    for variant in $VARIANTS; do
        set_quota 40 40 40
        use_lb $variant 40 40 40    # the weights stay as they were before the change
        dir=$OUT/$variant/r$rep; mkdir -p $dir
        echo "variant=$variant rate=$rate capacity=$capacity" > $dir/info.txt

        new_round
        record $((3 * TIME)) $dir
        wrk2 -t 4 -c 128 -d $((3 * TIME))s -R $rate --latency $URL > $dir/wrk2.txt &
        event $dir start
        sleep $TIME
        event $dir "backend 3 slow"
        set_quota 40 40 20
        sleep $TIME
        event $dir "backend 3 fast"
        set_quota 40 40 40
        wait

        echo "== $variant r$rep"
        python3 $HERE/report.py $dir
        sleep 5
    done
done
