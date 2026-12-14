#!/bin/bash
# R5: how much CPU does the agent itself take from C, idle and under full load?
# Run on A as root after r1 (it reuses r1's max.txt).
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$(date +%F)/r5; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/../r1/max.txt)
AGENT="^$REPO/xdp_lb_agent $C_IP"

for load in idle full; do
    # Nanoseconds the agent has run on a CPU, the first field of schedstat.
    before=$(ssh $C "cut -d ' ' -f 1 /proc/\$(pgrep -f '$AGENT')/schedstat")
    if [ $load = idle ]; then sleep 60; else wrk2 -t 4 -c 128 -d 60s -R $MAX $URL > $OUT/wrk2.txt; fi
    after=$(ssh $C "cut -d ' ' -f 1 /proc/\$(pgrep -f '$AGENT')/schedstat")
    echo "$load: agent used $(( (after - before) / 1000 )) us of CPU in 60 s" | tee -a $OUT/agent_cpu.txt
done
