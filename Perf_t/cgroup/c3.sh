#!/bin/bash
# C3: does each agent report C = its quota and U = how much of the quota is in use?
# Each backend gets no load, full load, then half load, straight from A. About 2 minutes.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/$(date +%F)/c3; mkdir -p $OUT
QUOTA="40 20 10"

echo "quota=${QUOTA// /,}" > $OUT/info.txt
ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true
set_quota $QUOTA
for load in idle full half; do
    for i in 1 2 3; do
        case $load in
            idle) continue ;;
            full) rate=1000000 ;;
            half) rate=$(awk '/^Requests\/sec/ {printf "%d", $2 / 2}' $OUT/full-b$i.txt) ;;
        esac
        wrk2 -t 1 -c 32 -d 30s -R $rate http://192.168.20$i.2:$PORT/1k > $OUT/$load-b$i.txt &
    done
    sleep 10
    # 10 s of agent answers, between two readings of the cgroups themselves
    ssh $C $REPO/Perf_t/cgroup/backends.sh | stamp > $OUT/$load-cgroup.txt
    python3 $HERE/../real_cpu/probe.py 21 192.168.201.2 192.168.202.2 192.168.203.2 > $OUT/$load-agent.txt
    ssh $C $REPO/Perf_t/cgroup/backends.sh | stamp >> $OUT/$load-cgroup.txt
    wait
    sleep 5
done
python3 $HERE/report.py $OUT
