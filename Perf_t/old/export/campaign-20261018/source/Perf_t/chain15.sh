#!/bin/bash
# ข้อ 1.5 (CPU ด้วย perf cycles) 5 rep: mode ที่ไม่ใช่ xdp ก่อน (B ไม่มี XDP อยู่แล้ว ไม่ reset)
# สลับ mode ทุก rep (ipvs nft ipt nginx) แล้วใส่ XDP ครั้งเดียว (reset การ์ด 1 ครั้ง) รัน xdp 5 rep
# ก้อนละ 1 mode 1 rep  ไม่พักระหว่างก้อน  ตรวจเครื่องก่อนและหลังทุกก้อน  เครื่องผิดปกติ = หยุดทั้งสาย
cd /root/XDP-Firewall/Perf_t
R=results/20261018
G=$R/1.5
B=root@192.168.100.20
OTHER="ipvs nft ipt nginx"
log() { echo "$(date '+%F %T') == chain: $*"; }
health() {
    local ok=1 ip
    ssh -n -o BatchMode=yes -o ConnectTimeout=5 $B "ip -br link show enp1s0f0 | grep -q ' UP ' &&
        [ \$(dmesg | grep -c 'Adapter removed') = $REMOVED0 ] &&
        for ip in 192.168.201.2 192.168.202.2 192.168.203.2; do ip route get \$ip | grep -q ' dev enp1s0f0 ' || exit 1; done" || ok=0
    for ip in 192.168.201.2 192.168.202.2 192.168.203.2 192.168.100.100; do ip route get $ip | grep -q " dev eno1 " || ok=0; done
    nft list table netdev mgmt_guard >/dev/null 2>&1 || ok=0
    curl -s -m 3 http://192.168.100.20:9100/metrics | grep -q '^node_perf_cpucycles_total' || ok=0
    if [ $ok = 1 ]; then log "health ok"; else log "health FAILED หยุดทั้งสาย"; fi
    [ $ok = 1 ]
}
note_bad() {
    local f bad=""
    for f in $1/*.meta; do grep -q '^traffic_error=\|^invalid=' $f && bad="$bad $(basename $f .meta)"; done
    [ -z "$bad" ] || log "เตือน $1 มีรอบ error/invalid:$bad"
}
chunk() {  # chunk <ชื่อ> <env ...>
    local name=$1; shift
    health || exit 1
    log "เริ่ม $name"
    env "$@" RUN_DIR=$G ./tcase/1.5.sh < /dev/null || { log "$name ล้มเหลว (exit $?) หยุด"; exit 1; }
    log "จบ $name"
    health || exit 1
}

REMOVED0=$(ssh -n -o BatchMode=yes $B 'dmesg | grep -c "Adapter removed"')
/opt/monitor/monitor.sh status
health || exit 1
for rep in 1 2 3 4 5; do
    for m in $OTHER; do chunk $m-r$rep TEST1_MODES=$m REPS=$rep B_REST_MODE=none; done
done
log "ใส่ XDP ที่ B"
ssh -n -o BatchMode=yes $B /root/XDP-Firewall/Perf_t/setup_b_lb.sh mode xdp || { log "mode xdp ล้มเหลว หยุด"; exit 1; }
sleep 60
ssh -n -o BatchMode=yes $B 'ip link show enp1s0f0 | grep -q prog/xdp' || { log "ไม่มี XDP บน B หยุด"; exit 1; }
for rep in 1 2 3 4 5; do chunk xdp-r$rep TEST1_MODES=xdp REPS=$rep; done
note_bad $G
log "จบ 1.5"
