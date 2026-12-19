#!/bin/bash
# Run on B: what the system tests need there.
#   b.sh cores N KHZ         the card interrupts only cores 0..N-1, and every core runs at KHZ
#   b.sh normal              undo that
#   b.sh measure SECONDS N   while A sends for SECONDS: packets in, out and dropped by the card,
#                            busy cores of 0..N-1, the busiest one in %, and cycles per second
#   b.sh vips COUNT LB       COUNT UDP VIPs from 10.100.0.1 on xdp, nft or ipt
#   b.sh time SECONDS LB     calls and mean ns of the code that picks a backend, and % of packets sent on
set -eu
HERE=$(realpath $(dirname $0))
source $HERE/../env.sh
cd $REPO
PIN=/sys/fs/bpf/xdp_lb_test

speed() {
    for cpu in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
        cat $cpu/cpuinfo_min_freq > $cpu/scaling_min_freq    # the minimum may never be above the maximum
        echo ${2:-$(cat $cpu/cpuinfo_max_freq)} > $cpu/scaling_max_freq
        echo ${1:-$(cat $cpu/cpuinfo_min_freq)} > $cpu/scaling_min_freq
    done
}

irqs() {
    awk -F : "/$B_IFACE/ {print \$1}" /proc/interrupts
}

neighbour() {
    ping -c 1 -W 1 $C_IP > /dev/null
    ip neigh replace $C_IP dev $B_IFACE nud $1 lladdr $(ip neigh show $C_IP dev $B_IFACE | awk '{print $3}')
}

card() {
    ethtool -S $B_IFACE | awk '$1 == "rx_pkts_nic:" {rx = $2} $1 == "tx_pkts_nic:" {tx = $2}
        $1 ~ /^rx_(missed_errors|no_dma_resources):/ {drop += $2} END {print rx, tx, drop}'
}

program() {
    bpftool -j prog show pinned $PIN/prog | python3 -c '
import json, sys
p = json.load(sys.stdin)
print(p.get("run_cnt", 0), p.get("run_time_ns", 0))'
}

case $1 in
cores)
    core=0
    for irq in $(irqs); do
        echo $((core++ % $2)) > /proc/irq/$irq/smp_affinity_list
    done
    speed $3 $3
    neighbour permanent    # an overloaded core would lose the ARP answers too
    # the default route leads to the faculty network: keep pktgen's sources and the VIPs of s3 off it
    ip route replace 10.200.0.0/16 via $A_IP dev $B_IFACE
    ip route replace blackhole 10.100.0.0/22
    ;;
normal)
    for irq in $(irqs); do
        echo 0-$(($(nproc) - 1)) > /proc/irq/$irq/smp_affinity_list
    done
    speed
    neighbour reachable
    ip route del 10.200.0.0/16 2> /dev/null || true
    ip route del blackhole 10.100.0.0/22 2> /dev/null || true
    ;;
measure)
    read rx0 tx0 drop0 <<< $(card)
    sleep 4
    # mperf counts only while the core is awake, tsc always
    cpu=$(perf stat -A -C 0-$(($3 - 1)) -x , -e msr/mperf/,msr/tsc/,cycles sleep $(($2 - 4)) 2>&1 | awk -F , -v s=$(($2 - 4)) '
        $4 ~ /mperf/ {awake[$1] = $2} $4 ~ /tsc/ {tsc[$1] = $2} $4 == "cycles" {cycles += $2}
        END {
            for (c in tsc) {busy = awake[c] / tsc[c]; sum += busy; if (busy > max) max = busy}
            printf "%.3f %.1f %.0f", sum, 100 * max, cycles / s
        }')
    sleep 4
    read rx tx drop <<< $(card)
    echo $((rx - rx0)) $((tx - tx0)) $((drop - drop0)) $cpu
    ;;
vips)
    $HERE/../cgroup/lb.sh none
    vips=$(python3 -c "for i in range(1, $2 + 1): print(f'10.100.{i // 256}.{i % 256} 192.168.20{(i - 1) % 3 + 1}.2')")
    case $3 in
    xdp)
        ./xdp_lb_userspace load conf/vip-$2.sql
        ./xdp_lb_userspace apply > /dev/null
        ;;
    nft)
        nft -f - <<NFT
table ip perf_lb {
    map vips { type ipv4_addr : ipv4_addr; elements = { $(sed 's/ / : /; s/$/,/' <<< "$vips") } }
    chain prerouting {
        type nat hook prerouting priority dstnat;
        udp dport $PORT dnat to ip daddr map @vips
    }
}
NFT
        ;;
    ipt)
        {
            echo "*nat"
            echo ":PERF_LB -"
            echo "-A PREROUTING -j PERF_LB"
            awk -v port=$PORT '{print "-A PERF_LB -d " $1 " -p udp --dport " port " -j DNAT --to-destination " $2}' <<< "$vips"
            echo "COMMIT"
        } | iptables-legacy-restore --noflush
        ;;
    esac
    ;;
time)
    case $3 in
        nft) probe=nf_tables:nft_do_chain filter='str(((struct nft_chain *)args->priv)->table->name) == "perf_lb"' ;;
        ipt) probe=ip_tables:ipt_do_table filter='args->state->hook == 0 && ((struct xt_table *)args->priv)->name == "nat"' ;;
    esac
    read rx0 tx0 drop <<< $(card)
    if [ $3 = xdp ]; then
        sysctl -qw kernel.bpf_stats_enabled=1
        read calls0 ns0 <<< $(program)
        sleep $2
        read calls ns <<< $(program)
        sysctl -qw kernel.bpf_stats_enabled=0
        [ $calls -gt $calls0 ] || { echo "no packet reached xdp_lb" >&2; exit 1; }
        result="$((calls - calls0)) $(((ns - ns0) / (calls - calls0)))"
    else
        result=$(bpftrace -e "kfunc:$probe /$filter/ { @start[cpu] = nsecs; }
            kretfunc:$probe /@start[cpu]/ { @ns = stats(nsecs - @start[cpu]); delete(@start[cpu]); }
            interval:s:$2 { clear(@start); exit(); }" | sed -n 's/^@ns: count \([0-9]*\), average \([0-9]*\),.*/\1 \2/p')
    fi
    read rx tx drop <<< $(card)
    echo $result $((100 * (tx - tx0) / (rx - rx0)))
    ;;
esac
