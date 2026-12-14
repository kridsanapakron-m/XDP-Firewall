# Settings and helpers for c0-c4, which run on A.
HERE=$(dirname "${BASH_SOURCE[0]}")
source $HERE/../env.sh
RESULTS=$HERE/../results/cgroup
URL=http://$VIP:$PORT/1k
VARIANTS="xdp-hash xdp-awfd ipvs-rr ipvs-wlc nft-rr ipt-rr nginx-lc haproxy-lc"
SCENARIOS="1-1-1 1-1-0.5 1-0.5-0.5 1-0.5-0.25"
declare -A QUOTAS=([1-1-1]="40 40 40" [1-1-0.5]="40 40 20" [1-0.5-0.5]="40 20 20" [1-0.5-0.25]="40 20 10")

# set_quota 40 20 10: CPU quota of backends 1 2 3, in % of one core
set_quota() {
    local quota=($@)
    for i in 1 2 3; do
        ssh $C systemctl set-property --runtime backend$i.scope CPUQuota=${quota[i-1]}%
    done
}

# use_lb VARIANT [W1 W2 W3]
use_lb() {
    ssh $B $REPO/Perf_t/cgroup/lb.sh "$@"
    # nft and iptables NAT the replies too, so they have to go back through B
    case $1 in
        nft-rr | ipt-rr) ssh $C ip route replace $A_IP/32 via $B_IP ;;
        *)               ssh $C ip route del $A_IP/32 via $B_IP 2>/dev/null || true ;;
    esac
    sleep 3
}

# c0 SCENARIO: the req/s that c0.sh measured
c0() {
    awk -v s=$1 '$1 == s {print $2}' $RESULTS/capacity.txt | grep . || { echo "run c0.sh first" >&2; exit 1; }
}

stamp() {
    while read -r line; do echo "$(date +%s.%N) $line"; done
}

event() {
    echo "$(date +%s.%N) $2" >> $1/events.txt
}

# record SECONDS DIR: backend counters every second, the awfd log, and a new user every 0.1 s
record() {
    ssh $C "for s in \$(seq $(($1 + 3))); do $REPO/Perf_t/cgroup/backends.sh; sleep 1; done" | stamp > $2/backends.txt &
    ssh $B timeout $(($1 + 3)) tail -n 0 -f /var/log/xdp_lb_awfd.log | stamp > $2/awfd.txt &
    local end=$((SECONDS + $1))
    while [ $SECONDS -lt $end ]; do
        curl -s -o /dev/null -m 5 -w "$(date +%s.%N) %{time_total} %{http_code}\n" $URL || true
        sleep 0.1
    done > $2/users.txt &
}
