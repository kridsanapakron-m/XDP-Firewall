#!/bin/bash
# R4: the agent stops answering for 15 s while users are served. What does awfd do, and do users see errors?
# Run on A after r1 (it uses r1's max.txt), 45 seconds.
set -eu
HERE=$(dirname $0)
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$DAY/r4; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/../r1/max.txt)
TIME=15
AGENT="$REPO/xdp_lb_agent $C_IP /sys/fs/cgroup"

ssh $B $REPO/Perf_t/check_b.sh
ssh $B timeout $((3 * TIME + 2)) tail -n 0 -f /var/log/xdp_lb_awfd.log |
    while read -r line; do echo "$(date +%s.%N) $line"; done > $OUT/awfd.txt &
wrk2 -t 4 -c 128 -d $((3 * TIME))s -R $((MAX * 50 / 100)) --latency $URL > $OUT/wrk2.txt &
sleep $TIME
echo "$(date +%s.%N) agent stopped" > $OUT/events.txt
ssh $C "pkill -f '^$AGENT'"
sleep $TIME
echo "$(date +%s.%N) agent started" >> $OUT/events.txt
ssh $C "setsid $AGENT > /var/log/real_cpu-agent.log 2>&1 < /dev/null &"    # as in setup_c.sh
wait

cat $OUT/events.txt
# awfd's rounds as "count time U w", repeated rounds folded into one line
awk '{sub("U=", "", $4); sub("w=", "", $6); print $1, "U=" $4 / 10 "%", "w=" $6}' $OUT/awfd.txt | uniq -f 1 -c
grep -E "Requests/sec|Socket errors|Non-2xx" $OUT/wrk2.txt
