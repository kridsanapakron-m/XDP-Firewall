#!/bin/bash
# C1: each load balancer in front of backends of unequal strength, at rising load.
# Run on A after c0. One rep takes about 2.7 hours; "./c1.sh 2" runs only rep 2.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/$DAY/c1
REPS=3
LEVELS="50 60 70 80 90 sat"    # % of C0; sat = as fast as the backends answer
TIME=40

for rep in ${@:-$(seq $REPS)}; do
    for scenario in $SCENARIOS; do
        quota=${QUOTAS[$scenario]}
        capacity=$(c0 $scenario)
        set_quota $quota
        for variant in $VARIANTS; do
            use_lb $variant $quota    # the weighted variants get the quotas as weights
            for level in $LEVELS; do
                dir=$OUT/$scenario/$variant/$level-r$rep; mkdir -p $dir
                if [ $level = sat ]; then rate=1000000; else rate=$((capacity * level / 100)); fi
                echo "scenario=$scenario variant=$variant level=$level rate=$rate capacity=$capacity quota=${quota// /,}" > $dir/info.txt

                new_round
                ssh $C $REPO/Perf_t/cgroup/backends.sh > $dir/c-before.txt
                wrk2 -t 4 -c 128 -d ${TIME}s -R $rate --latency $URL > $dir/wrk2.txt &
                sleep $((TIME / 4))
                ssh $B LC_ALL=C mpstat 1 $((TIME / 2)) > $dir/b-mpstat.txt
                wait
                ssh $C $REPO/Perf_t/cgroup/backends.sh > $dir/c-after.txt
                python3 $HERE/report.py $dir
                sleep 5
            done
        done
    done
done
