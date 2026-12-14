#!/bin/bash
# C2: backend 3 loses half its CPU at second 30 and gets it back at second 60, while users are
# being served. Which load balancer moves work away from it, and how fast? Run on A as root
# after c0. One rep takes about 15 minutes.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/cgroup/$(date +%F)/c2; mkdir -p $OUT
URL=http://$VIP:$PORT/1k
REPS=3
VARIANTS="xdp-hash xdp-awfd ipvs-rr ipvs-wlc nft-rr ipt-rr nginx-lc haproxy-lc"
LEVEL=70    # % of C0 of 1-1-0.5, the strength while backend 3 is slow
capacity=$(awk '$1 == "1-1-0.5" {print $2}' $HERE/../results/cgroup/capacity.txt)
[ -n "$capacity" ] || { echo "no C0 for 1-1-0.5, run c0.sh first"; exit 1; }

for rep in $(seq $REPS); do
    for variant in $VARIANTS; do
        for i in 1 2 3; do ssh $C systemctl set-property --runtime backend$i.scope CPUQuota=40%; done
        ssh $B $REPO/Perf_t/cgroup/lb.sh $variant 40 40 40     # weights as set up before the change
        case $variant in
            nft-rr | ipt-rr) ssh $C ip route replace $A_IP/32 via $B_IP ;;
            *)               ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true ;;
        esac
        sleep 3
        dir=$OUT/$variant/r$rep; mkdir -p $dir
        echo "test=c2 variant=$variant level=$LEVEL rate=$((capacity * LEVEL / 100)) capacity=$capacity" > $dir/info.txt

        # Every line gets A's clock: backend counters each second, awfd's rounds, and one
        # new user every 0.1 s who opens a connection, asks for /1k once and notes the time.
        ssh $C "for s in \$(seq 93); do $REPO/Perf_t/cgroup/backends.sh; sleep 1; done" |
            while read -r line; do echo "$(date +%s.%N) $line"; done > $dir/backends.txt &
        if [ $variant = xdp-awfd ]; then
            ssh $B timeout 93 tail -n 0 -f /var/log/xdp_lb_awfd.log |
                while read -r line; do echo "$(date +%s.%N) $line"; done > $dir/awfd.txt &
        fi
        end=$((SECONDS + 90))
        while [ $SECONDS -lt $end ]; do
            curl -s -o /dev/null -m 5 -w "$(date +%s.%N) %{time_total} %{http_code}\n" $URL || true
            sleep 0.1
        done > $dir/users.txt &
        wrk2 -t 4 -c 128 -d 90s -R $((capacity * LEVEL / 100)) --latency $URL > $dir/wrk2.txt &
        echo "$(date +%s.%N) start" > $dir/events.txt
        sleep 30
        echo "$(date +%s.%N) backend 3 slow" >> $dir/events.txt
        ssh $C systemctl set-property --runtime backend3.scope CPUQuota=20%
        sleep 30
        echo "$(date +%s.%N) backend 3 fast" >> $dir/events.txt
        ssh $C systemctl set-property --runtime backend3.scope CPUQuota=40%
        wait
        echo "== $variant r$rep"
        python3 $HERE/report.py $dir
        sleep 5
    done
done
