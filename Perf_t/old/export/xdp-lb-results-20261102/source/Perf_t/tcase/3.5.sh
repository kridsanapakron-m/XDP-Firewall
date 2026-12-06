#!/bin/bash
# ข้อ 3.5  จำนวน fragment ต่อ datagram กับต้นทุนต่อ packet
#
# เป้าหมาย  CPU ต่อ packet และต่อ datagram ของ xdp เมื่อ datagram ถูกแบ่งเป็น N ชิ้น
#           ชิ้นแรกหา backend (awfd + conn_map) แล้วบันทึกลง frag_cache_map  อีก N − 1 ชิ้นค้นจาก frag_cache_map
# factor    N = TEST35_FRAGS (1 ถึง 10  N = 1 คือไม่แบ่ง)
# คงที่     fragment handling เปิด, mode xdp (algo ecmp ไม่มี daemon), B ใช้ทุก core ตามปกติ (IRQ ของคิว q อยู่ core q % 4)
#           อัตรา packet เท่ากันทุก N = TEST35_PPS 100k (datagram/s = TEST35_PPS ÷ N), ทุกชิ้น frame 90 B (IP payload 56 B)
#           ต่ำพอให้ NIC ของ C (e1000e คิวเดียว) ประกอบได้ทัน
#           datagram UDP ไป VIP:8081, 1,000 flow (EST), tcpreplay, ยิง 60 s แล้วพัก 10 s, รอบ idle 60 s ต่อ rep, 10 rep
# วัด CPU   perf stat ทุก CPU ของ B ทุก 1 วินาที: core ที่ใช้รวม = ref-cycles ÷ (วินาที × TSC)  node_exporter ต้องหยุด
# ผล        results/<ชุด>/3.5/<id>-r<rep>.{meta,client,a0,a1,b0,b1,c0,c1,perf.csv,cpu-{a,b,c}.json.gz}, frag<N>.pcap  และ report.txt
# รัน       sudo ./tcase/3.5.sh  |  ./tcase/3.5.sh plan  |  ./tcase/3.5.sh report [dir]
#           ปรับค่าผ่าน env เช่น REPS=1 DURATION=5 RUN_DIR=results/x sudo -E ./tcase/3.5.sh  (RESUME=1 ข้ามรอบที่เสร็จแล้ว)
# แทนข้อ 3.5 เดิม (frag cache ถูก flood ด้วย source สุ่ม ด้วย hping3)  ลบเมื่อ 2026-10-29
#
# ===== การตั้งเครื่องของข้อนี้ =====
# B mode xdp, C mode guarded quota 100% เหมือนข้อ 1.1  ดู tcase/1.1.sh
#
# --- B: เปิด fragment handling  (B$ setup_b_lb.sh feature fragment on)  ตั้งกลับทุกครั้งที่ reset ---
#   source /root/XDP-Firewall/Perf_t/perf_env.sh
#   $REPO/xdp_lb_ctl fragment on
#
# --- A: ยิงหนึ่งรอบด้วย tcpreplay  (ตัวอย่าง N = 4 ที่ 100k packet/s = 25k datagram/s 60 s) ---
#   # frag4.pcap สร้างด้วย frag_pcap 4 ใน tcase/run_lib.sh: 16,384 datagram แต่ละอันแบ่ง 4 ชิ้น IP payload ชิ้นละ 56 B
#   tcpreplay -i $CLIENT_IFACE -K --pps=100000 --duration=60 --loop=0 frag4.pcap
#
# --- C: datagram ที่ backend ประกอบได้ (ก่อนและหลังยิง) ---
#   for i in 1 2 3; do ip netns exec server_$i nft list counter inet perf_sink udp_frag_in; done
#
# ===== ขั้นตอน =====
# shellcheck disable=SC2086,SC2034   # แยกคำโดยตั้งใจ, rep ใช้ใน run_lib.sh
DURATION=${DURATION:-60}
IDLE_DURATION=${IDLE_DURATION:-60}
REPS_TEST3=${REPS_TEST3:-${REPS:-10}}
TEST35_FRAGS=${TEST35_FRAGS:-"1 2 3 4 5 6 7 8 9 10"}
TEST35_PPS=${TEST35_PPS:-100000}
TEST3_REST=${TEST3_REST:-10}               # พักหลังยิงแต่ละจุด (s)
# shellcheck source=run_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/run_lib.sh"

# datagram ที่ tcpreplay ส่งจริงในรอบนี้
sent_of() { sed -n 's/^traffic:.* sent=\([0-9]*\) .*/\1/p' "$out.client"; }

# หนึ่งรอบ: datagram แบ่ง <N> ชิ้นที่ TEST35_PPS packet/s ไป VIP 60 s แล้วพัก 10 s
one_round() {
    local frags=$1 fwd0 fwd1 s0 s1 f0 f1
    round_begin $TEST-$frags $(( DURATION + TEST3_REST )) "test=$TEST variant=xdp fragment=on frags=$frags \
pps=$TEST35_PPS dps=$(( TEST35_PPS / frags )) profile=est flows=1000 duration=$DURATION" || return 0
    # ขั้นที่ 1  รีเซ็ต B (fragment on)
    reset_b
    # ขั้นที่ 2  เก็บตัวนับก่อนยิงของ A B C แล้วเริ่ม mpstat และ perf stat
    s0=$(cmd b "$B_STATS")
    f0=$(cmd c "$C_UDP_FRAG_IN")
    read_counters 0
    cpu_begin
    perf_begin
    # ขั้นที่ 3  ยิง: tcpreplay frag<N>.pcap ที่ TEST35_PPS packet/s  60 s  ไป VIP:8081
    traffic frag $frags $TEST35_PPS $DURATION
    # ขั้นที่ 4  หยุด perf (สรุปลง .meta) และ mpstat  เก็บตัวนับหลังยิง  ตรวจว่ายิงได้ ≥ 95% ของเป้า
    perf_end
    cpu_end
    read_counters 1
    round_end
    # ขั้นที่ 5  แสดงตัวนับ frag, datagram ที่ประกอบได้ และ CPU ต่อ packet / ต่อ datagram แล้วพัก 10 s
    s1=$(cmd b "$B_STATS")
    f1=$(cmd c "$C_UDP_FRAG_IN")
    fwd0=$(field xdp_redirect <<< "$s0") fwd1=$(field xdp_redirect <<< "$s1")
    delta "B ส่งต่อ (packet)" "$fwd0" "$fwd1"
    delta "B frag_hit" "$(field frag_hit <<< "$s0")" "$(field frag_hit <<< "$s1")"
    delta "B frag_miss" "$(field frag_miss <<< "$s0")" "$(field frag_miss <<< "$s1")"
    delta "C udp_frag_in (ประกอบได้)" "$f0" "$f1"
    per_unit packet $(( fwd1 - fwd0 ))
    per_unit datagram $(sent_of)
    sleep $TEST3_REST
}

t3_5() {
    local frags
    perf_start_check
    # เตรียม: C$ setup_c_server.sh mode guarded + quota 100%   B$ setup_b_lb.sh mode xdp + feature fragment on
    on_c mode guarded
    on_c quota ${QUOTA[equal]} >/dev/null
    on_b mode xdp >/dev/null
    on_b feature fragment on
    if [ -z "$PLAN" ]; then for frags in $TEST35_FRAGS; do frag_pcap $frags >/dev/null; done; fi
    for rep in $(seq $REPS_TEST3); do
        idle_perf $TEST-fragment "test=$TEST variant=xdp fragment=on"
        for frags in $TEST35_FRAGS; do one_round $frags; done
    done
    restore                                             # คืน B = xdp (fragment off), C = guarded
}

run_one 3.5 "$@"
