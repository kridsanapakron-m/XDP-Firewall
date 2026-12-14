#!/bin/bash
# C3: inside a cgroup, does the agent report C as the CPU quota and U as the part of the
# quota in use? Each backend is loaded directly, not at all, as fast as it answers, then at half.
# Run on A as root after setup_a/b/c. Takes about 2 minutes.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/cgroup/$(date +%F)/c3; mkdir -p $OUT
quota=(40 20 10)

for i in 1 2 3; do ssh $C systemctl set-property --runtime backend$i.scope CPUQuota=${quota[i-1]}%; done
: > $OUT/summary.txt
for load in idle full half; do
    for i in 1 2 3; do
        case $load in
            full) rate=1000000 ;;
            half) rate=$(awk '/^Requests\/sec/ {printf "%d", $2 / 2}' $OUT/full-b$i.txt) ;;
        esac
        if [ $load != idle ]; then
            wrk2 -t 1 -c 32 -d 30s -R $rate http://192.168.20$i.2:$PORT/1k > $OUT/$load-b$i.txt &
        fi
    done
    sleep 10
    # 10 s of the agents' answers, between two readings of the cgroups themselves. The first
    # answer is dropped: it covers the time since the previous question, before this step.
    start=$(date +%s.%N)
    ssh $C $REPO/Perf_t/cgroup/backends.sh > $OUT/$load-cgroup.txt
    python3 $HERE/../real_cpu/probe.py 192.168.201.2 21 | tail -n +2 > $OUT/$load-agent-b1.txt &
    python3 $HERE/../real_cpu/probe.py 192.168.202.2 21 | tail -n +2 > $OUT/$load-agent-b2.txt &
    python3 $HERE/../real_cpu/probe.py 192.168.203.2 21 | tail -n +2 > $OUT/$load-agent-b3.txt
    sleep 0.5
    ssh $C $REPO/Perf_t/cgroup/backends.sh >> $OUT/$load-cgroup.txt
    end=$(date +%s.%N)
    wait
    for i in 1 2 3; do
        printf "%-4s b%s quota %2s%% | agent: %s | cgroup: %s\n" $load $i ${quota[i-1]} \
            "$(awk '{sub("U=", "", $1); sub("%", "", $1); u += $1; c = $2} END {printf "U=%5.1f%% %s CPUs", u / NR, c}' $OUT/$load-agent-b$i.txt)" \
            "$(awk -v f=$((3 * i - 1)) -v q=${quota[i-1]} -v t=$(awk "BEGIN {print $end - $start}") \
                'NR == 1 {used = -$f} NR == 2 {used += $f} END {printf "U=%5.1f%% C=%.2f CPUs", used / 1e6 / t / q * 1e4, q / 100}' $OUT/$load-cgroup.txt)"
    done | tee -a $OUT/summary.txt
    sleep 5
done
