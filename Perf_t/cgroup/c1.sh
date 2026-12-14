#!/bin/bash
# C1: three backends of unequal strength behind each load balancer, at rising load.
# How much of the load do users get served, how long do they wait, and does each backend get
# work in proportion to its strength? Run on A as root after c0. One rep takes about 2.7 hours.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/cgroup/$(date +%F)/c1; mkdir -p $OUT
URL=http://$VIP:$PORT/1k
REPS=3
SCENARIOS="1-1-1 1-1-0.5 1-0.5-0.5 1-0.5-0.25"
VARIANTS="xdp-hash xdp-awfd ipvs-rr ipvs-wlc nft-rr ipt-rr nginx-lc haproxy-lc"
LEVELS="50 60 70 80 90 sat"    # % of C0 of the scenario; sat = as fast as the backends answer
declare -A QUOTAS=([1-1-1]="40 40 40" [1-1-0.5]="40 40 20" [1-0.5-0.5]="40 20 20" [1-0.5-0.25]="40 20 10")

for rep in $(seq $REPS); do
    for scenario in $SCENARIOS; do
        quota=(${QUOTAS[$scenario]})
        for i in 1 2 3; do ssh $C systemctl set-property --runtime backend$i.scope CPUQuota=${quota[i-1]}%; done
        capacity=$(awk -v s=$scenario '$1 == s {print $2}' $HERE/../results/cgroup/capacity.txt)
        [ -n "$capacity" ] || { echo "no C0 for $scenario, run c0.sh first"; exit 1; }

        for variant in $VARIANTS; do
            # The weighted variants are told the strength of each backend (the quota).
            ssh $B $REPO/Perf_t/cgroup/lb.sh $variant ${quota[@]}
            case $variant in
                nft-rr | ipt-rr) ssh $C ip route replace $A_IP/32 via $B_IP ;;
                *)               ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true ;;
            esac
            sleep 3

            for level in $LEVELS; do
                dir=$OUT/$scenario/$variant/$level-r$rep; mkdir -p $dir
                rate=$([ $level = sat ] && echo 1000000 || echo $((capacity * level / 100)))
                echo "scenario=$scenario variant=$variant level=$level rate=$rate capacity=$capacity quota=${QUOTAS[$scenario]// /,}" > $dir/info.txt

                # 40 s of load; B's CPU and awfd's weights are read from second 10 to 30.
                ssh $C $REPO/Perf_t/cgroup/backends.sh > $dir/c-before.txt
                wrk2 -t 4 -c 128 -d 40s -R $rate --latency $URL > $dir/wrk2.txt &
                sleep 10
                ssh $B LC_ALL=C mpstat -P ALL 1 20 > $dir/b-mpstat.txt &
                if [ $variant = xdp-awfd ]; then ssh $B timeout 20 tail -n 0 -f /var/log/xdp_lb_awfd.log > $dir/awfd.txt & fi
                wait
                ssh $C $REPO/Perf_t/cgroup/backends.sh > $dir/c-after.txt
                python3 $HERE/report.py $dir
                sleep 5
            done
        done
    done
done
