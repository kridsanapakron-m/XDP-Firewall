#!/bin/bash
# R4: what happens when the agent stops answering for 15 s while users are being served?
# Run on A as root after r1 (it reuses r1's max.txt).
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$(date +%F)/r4; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/../r1/max.txt)

ssh $B timeout 47 tail -n 0 -f /var/log/xdp_lb_awfd.log |
    while read -r line; do echo "$(date +%s.%N) $line"; done > $OUT/awfd.txt &
wrk2 -t 4 -c 128 -d 45s -R $((MAX * 50 / 100)) --latency $URL > $OUT/wrk2.txt &
sleep 15
echo "$(date +%s.%N) agent stopped" > $OUT/events.txt
ssh $C "pkill -f '^$REPO/xdp_lb_agent $C_IP'"
sleep 15
echo "$(date +%s.%N) agent started" >> $OUT/events.txt
ssh $C "setsid $REPO/xdp_lb_agent $C_IP /sys/fs/cgroup > /var/log/real_cpu-agent.log 2>&1 < /dev/null &"
wait

cat $OUT/events.txt
awk '{sub("U=", "", $4); sub("w=", "", $6); print $1, "U=" $4 / 10 "%", "w=" $6}' $OUT/awfd.txt | uniq -f 1 -c
grep "Requests/sec" $OUT/wrk2.txt
grep -E "Socket errors|Non-2xx" $OUT/wrk2.txt || echo "no socket errors, no non-2xx responses"
