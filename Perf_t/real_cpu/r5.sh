#!/bin/bash
# R5: how much CPU does the agent itself take from C, idle and under full load?
# Run on A after r1 (it uses r1's max.txt), 2 minutes.
set -eu
HERE=$(dirname $0)
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$DAY/r5; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/../r1/max.txt)
TIME=60

# ns the agent has run on a CPU (the first field of schedstat)
agent_ns() {
    ssh $C "cut -d ' ' -f 1 /proc/\$(pgrep -f '^$REPO/xdp_lb_agent $C_IP')/schedstat"
}

ssh $B $REPO/Perf_t/check_b.sh
: > $OUT/agent_cpu.txt
for load in idle full; do
    before=$(agent_ns)
    if [ $load = idle ]; then sleep $TIME; else wrk2 -t 4 -c 128 -d ${TIME}s -R $MAX $URL > $OUT/wrk2.txt; fi
    after=$(agent_ns)
    echo "$load: the agent used $(((after - before) / 1000)) us of CPU in $TIME s" | tee -a $OUT/agent_cpu.txt
done
