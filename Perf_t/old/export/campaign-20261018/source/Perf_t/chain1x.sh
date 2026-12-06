#!/bin/bash
# ข้อ 1.2 1.3 1.4 รอบละ 60 s (ค่าเริ่มต้นของ tcase): ใส่ XDP ที่ B (reset การ์ด 1 ครั้ง) รัน xdp ทุกข้อก่อน
# แล้วรัน mode อื่นทีละ mode (การ์ดไม่ reset อีก: ถอด XDP ครั้งเดียวตอน mode แรก)  ไม่พักระหว่างก้อน
# ตรวจเครื่องก่อนและหลังทุกก้อน  เครื่องผิดปกติ = หยุดทั้งสาย
cd /root/XDP-Firewall/Perf_t
R=results/20261018
B=root@192.168.100.20
OTHER="ipvs nft ipt nginx haproxy"
log() { echo "$(date '+%F %T') == chain: $*"; }
health() {
    local ok=1 ip
    ssh -n -o BatchMode=yes -o ConnectTimeout=5 $B "ip -br link show enp1s0f0 | grep -q ' UP ' &&
        [ \$(dmesg | grep -c 'Adapter removed') = $REMOVED0 ] &&
        for ip in 192.168.201.2 192.168.202.2 192.168.203.2; do ip route get \$ip | grep -q ' dev enp1s0f0 ' || exit 1; done" || ok=0
    for ip in 192.168.201.2 192.168.202.2 192.168.203.2 192.168.100.100; do ip route get $ip | grep -q " dev eno1 " || ok=0; done
    nft list table netdev mgmt_guard >/dev/null 2>&1 || ok=0
    if [ $ok = 1 ]; then log "health ok"; else log "health FAILED หยุดทั้งสาย"; fi
    [ $ok = 1 ]
}
# รอบ traffic_error หรือ invalid: บันทึกไว้แล้วไปต่อ
note_bad() {
    local f bad=""
    for f in $1/*.meta; do grep -q '^traffic_error=\|^invalid=' $f && bad="$bad $(basename $f .meta)"; done
    [ -z "$bad" ] || log "เตือน $1 มีรอบ error/invalid:$bad"
}
chunk() {  # chunk <ข้อ> <env ...>
    local t=$1; shift
    health || exit 1
    log "เริ่ม $t $*"
    env "$@" RUN_DIR=$R/$t-60s ./tcase/$t.sh || { log "$t ล้มเหลว (exit $?) หยุด"; exit 1; }
    log "จบ $t $*"
    health || exit 1
}

REMOVED0=$(ssh -n -o BatchMode=yes $B 'dmesg | grep -c "Adapter removed"')
health || exit 1
log "ใส่ XDP ที่ B"
ssh -n -o BatchMode=yes $B /root/XDP-Firewall/Perf_t/setup_b_lb.sh mode xdp || { log "mode xdp ล้มเหลว หยุด"; exit 1; }
sleep 60
ssh -n -o BatchMode=yes $B 'ip link show enp1s0f0 | grep -q prog/xdp' || { log "ไม่มี XDP บน B หยุด"; exit 1; }
for t in 1.2 1.3 1.4; do chunk $t TEST1_MODES=xdp; done
for t in 1.2 1.3 1.4; do
    for m in $OTHER; do chunk $t TEST1_MODES=$m B_REST_MODE=none; done
    note_bad $R/$t-60s
done
log "จบ 1.2 1.3 1.4 (60 s)"
