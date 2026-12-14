#!/bin/bash
# C4: the agent of backend 3 stops for 20 s while xdp-awfd serves users at 1:1:1.
# awfd then treats backend 3 as full. What happens to its share and to the users?
# Run on A as root after c0. Takes about 4 minutes.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/cgroup/$(date +%F)/c4; mkdir -p $OUT
URL=http://$VIP:$PORT/1k
REPS=3
LEVEL=50    # % of C0 of 1-1-1, so backends 1 and 2 can still carry it alone (75% each)
capacity=$(awk '$1 == "1-1-1" {print $2}' $HERE/../results/cgroup/capacity.txt)
[ -n "$capacity" ] || { echo "no C0 for 1-1-1, run c0.sh first"; exit 1; }
AGENT3="$REPO/xdp_lb_agent 192.168.203.2 /sys/fs/cgroup/system.slice/backend3.scope"

for i in 1 2 3; do ssh $C systemctl set-property --runtime backend$i.scope CPUQuota=40%; done
ssh $B $REPO/Perf_t/cgroup/lb.sh xdp-awfd
ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true
sleep 5
for rep in $(seq $REPS); do
    dir=$OUT/r$rep; mkdir -p $dir
    echo "test=c4 variant=xdp-awfd level=$LEVEL rate=$((capacity * LEVEL / 100)) capacity=$capacity" > $dir/info.txt

    ssh $C "for s in \$(seq 63); do $REPO/Perf_t/cgroup/backends.sh; sleep 1; done" |
        while read -r line; do echo "$(date +%s.%N) $line"; done > $dir/backends.txt &
    ssh $B timeout 63 tail -n 0 -f /var/log/xdp_lb_awfd.log |
        while read -r line; do echo "$(date +%s.%N) $line"; done > $dir/awfd.txt &
    end=$((SECONDS + 60))
    while [ $SECONDS -lt $end ]; do
        curl -s -o /dev/null -m 5 -w "$(date +%s.%N) %{time_total} %{http_code}\n" $URL || true
        sleep 0.1
    done > $dir/users.txt &
    wrk2 -t 4 -c 128 -d 60s -R $((capacity * LEVEL / 100)) --latency $URL > $dir/wrk2.txt &
    echo "$(date +%s.%N) start" > $dir/events.txt
    sleep 20
    echo "$(date +%s.%N) agent 3 stopped" >> $dir/events.txt
    ssh $C "pkill -f '^$AGENT3'"
    sleep 20
    echo "$(date +%s.%N) agent 3 started" >> $dir/events.txt
    ssh $C "setsid taskset -c 4 nsenter --net=/var/run/netns/server_3 $AGENT3 > /var/log/cgroup-agent3.log 2>&1 < /dev/null &"
    wait
    echo "== r$rep"
    python3 $HERE/report.py $dir
    sleep 5
done
