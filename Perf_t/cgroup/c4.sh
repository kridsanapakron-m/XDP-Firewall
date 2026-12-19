#!/bin/bash
# C4: the agent of backend 3 stops for the middle 20 s of a 60 s run with xdp-awfd at 1:1:1.
# Does work move to backends 1 and 2, and do users notice? Run on A after c0, about 4 minutes.
set -eu
source $(dirname $0)/lib.sh
OUT=$RESULTS/$DAY/c4
REPS=3
TIME=20
capacity=$(c0 1-1-1)
rate=$((capacity * 50 / 100))    # backends 1 and 2 can still carry this alone
AGENT3="$REPO/xdp_lb_agent 192.168.203.2 /sys/fs/cgroup/system.slice/backend3.scope"

set_quota 40 40 40
use_lb xdp-awfd
for rep in $(seq $REPS); do
    dir=$OUT/r$rep; mkdir -p $dir
    echo "variant=xdp-awfd rate=$rate capacity=$capacity" > $dir/info.txt

    new_round
    record $((3 * TIME)) $dir
    wrk2 -t 4 -c 128 -d $((3 * TIME))s -R $rate --latency $URL > $dir/wrk2.txt &
    event $dir start
    sleep $TIME
    event $dir "agent 3 stopped"
    ssh $C "pkill -f '^$AGENT3'"
    sleep $TIME
    event $dir "agent 3 started"    # the same command as in setup_c.sh
    ssh $C "setsid taskset -c 4 nsenter --net=/var/run/netns/server_3 $AGENT3 > /var/log/cgroup-agent3.log 2>&1 < /dev/null &"
    wait

    echo "== r$rep"
    python3 $HERE/report.py $dir
    sleep 5
done
