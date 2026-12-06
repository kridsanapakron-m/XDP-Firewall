#!/bin/bash
# ข้อ 3.3  fragment อย่างเดียว: ปิด/เปิด fragment handling แล้ว datagram ไปถึง backend ไหม และใช้ CPU เท่าไร
#
# เป้าหมาย  % datagram ที่ backend ประกอบได้ และ % ของ 1 core ที่ B ใช้เมื่อทุก packet เป็น fragment
#           ปิด: fragment ผ่าน XDP ขึ้น kernel ของ B (XDP_PASS) ซึ่งเป็นเจ้าของ VIP จึงไม่ถึง backend
# factor    fragment = off, on  ×  datagram/s = TEST33_DPS (20k ถึง 200k ขั้นละ 20k = 40k ถึง 400k packet/s)
#           ไม่เกิน 400k packet/s: tcpreplay บน A ยิงได้ ~700k  และ NIC ของ C (e1000e คิวเดียว) ทิ้ง packet ที่ ~500k
# คงที่     mode xdp (algo ecmp ไม่มี daemon), B ใช้ core 0 core เดียวแบบข้อ 1.6 (IRQ ทุกคิวอยู่ core 0), ไม่มี UDP ปกติปน
#           datagram UDP ไป VIP:8081 แบ่ง 2 fragment ชิ้นละ frame 90 B, 1,000 flow (EST), tcpreplay,
#           ยิง 60 s แล้วพัก 10 s, รอบ idle 60 s ต่อ fragment ต่อ rep, 10 rep, bpf_stats ปิด
# วัด CPU   perf stat ของ CPU 0 และ 4 ทุก 1 วินาที: % ของ core 0 = ref-cycles ÷ (วินาที × TSC)  node_exporter ต้องหยุด
#           ชุดที่ B ใช้ทุก core (2026-10-30) เก็บไว้ที่ results/<ชุด>/3.3-allcore
# ผล        results/<ชุด>/3.3/<id>-r<rep>.{meta,client,a0,a1,b0,b1,c0,c1,perf.csv,cpu-{a,b,c}.json.gz}, frag2.pcap  และ report.txt
# รัน       sudo ./tcase/3.3.sh  |  ./tcase/3.3.sh plan  |  ./tcase/3.3.sh report [dir]
#           ปรับค่าผ่าน env เช่น REPS=1 DURATION=5 RUN_DIR=results/x sudo -E ./tcase/3.3.sh  (RESUME=1 ข้ามรอบที่เสร็จแล้ว)
# แทนข้อ 3.3 เดิม (fragment 10-90% ปนกับ UDP ปกติ ด้วย hping3)  ลบเมื่อ 2026-10-29
#
# ===== การตั้งเครื่องของข้อนี้ =====
# B mode xdp, C mode guarded quota 100% เหมือนข้อ 1.1  B ใช้ core 0 เหมือนข้อ 1.6  ดู tcase/1.1.sh 1.6.sh
#
# --- B: ปิด/เปิด fragment handling  (B$ setup_b_lb.sh feature fragment off|on)  ตั้งกลับทุกครั้งที่ reset ---
#   source /root/XDP-Firewall/Perf_t/perf_env.sh
#   $REPO/xdp_lb_ctl fragment off                  # หรือ on
#
# --- A: ยิงหนึ่งรอบด้วย tcpreplay  (ตัวอย่าง 20k datagram/s = 40k packet/s 60 s) ---
#   # frag2.pcap สร้างด้วย frag_pcap 2 ใน tcase/run_lib.sh: 16,384 datagram แต่ละอันแบ่ง 2 ชิ้น IP payload ชิ้นละ 56 B
#   tcpreplay -i $CLIENT_IFACE -K --pps=40000 --duration=60 --loop=0 frag2.pcap
#
# --- C: datagram ที่ backend ประกอบได้ (ก่อนและหลังยิง) ---
#   for i in 1 2 3; do ip netns exec server_$i nft list counter inet perf_sink udp_frag_in; done
#
# ===== ขั้นตอน =====
# shellcheck disable=SC2086,SC2034   # แยกคำโดยตั้งใจ, rep ใช้ใน run_lib.sh
DURATION=${DURATION:-60}
IDLE_DURATION=${IDLE_DURATION:-60}
REPS_TEST3=${REPS_TEST3:-${REPS:-10}}
TEST33_DPS=${TEST33_DPS:-"20000 40000 60000 80000 100000 120000 140000 160000 180000 200000"}
TEST3_REST=${TEST3_REST:-10}               # พักหลังยิงแต่ละจุด (s)
# shellcheck source=run_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/run_lib.sh"

# datagram ที่ tcpreplay ส่งจริงในรอบนี้
sent_of() { sed -n 's/^traffic:.* sent=\([0-9]*\) .*/\1/p' "$out.client"; }

# หนึ่งรอบ: datagram แบ่ง 2 fragment ที่ <datagram/s> ไป VIP 60 s แล้วพัก 10 s
one_round() {
    local fragment=$1 dps=$2 f0 f1
    round_begin $TEST-$fragment-$dps $(( DURATION + TEST3_REST )) "test=$TEST variant=xdp fragment=$fragment lb_cores=1 frags=2 \
dps=$dps pps=$(( dps * 2 )) profile=est flows=1000 duration=$DURATION" || return 0
    # ขั้นที่ 1  รีเซ็ต B (fragment ตามที่ตั้งไว้) แล้วให้ xdp ใช้ core 0 core เดียว
    reset_one_core
    # ขั้นที่ 2  เก็บตัวนับก่อนยิงของ A B C แล้วเริ่ม mpstat และ perf stat ของ CPU 0 และ 4
    f0=$(cmd c "$C_UDP_FRAG_IN")
    read_counters 0
    cpu_begin
    core0_begin
    # ขั้นที่ 3  ยิง: tcpreplay frag2.pcap ที่ <datagram/s> × 2 packet/s  60 s  ไป VIP:8081
    traffic frag 2 $(( dps * 2 )) $DURATION
    # ขั้นที่ 4  หยุด perf (สรุปลง .meta) และ mpstat  เก็บตัวนับหลังยิง  ตรวจว่ายิงได้ ≥ 95% ของเป้า
    core0_end
    cpu_end
    read_counters 1
    round_end
    # ขั้นที่ 5  แสดง datagram ที่ backend ประกอบได้ และ CPU ต่อ datagram แล้วพัก 10 s
    f1=$(cmd c "$C_UDP_FRAG_IN")
    delta "C udp_frag_in (ประกอบได้)" "$f0" "$f1"
    echo "  ส่งถึง backend                  $(( (f1 - f0) * 100 / $(sent_of) ))% ของ $(sent_of) datagram"
    per_unit0 datagram $(sent_of)
    sleep $TEST3_REST
}

t3_3() {
    local fragment dps
    one_core_start
    # เตรียม: C$ setup_c_server.sh mode guarded + quota 100%   B$ setup_b_lb.sh mode xdp
    on_c mode guarded
    on_c quota ${QUOTA[equal]} >/dev/null
    on_b mode xdp >/dev/null
    if [ -z "$PLAN" ]; then frag_pcap 2 >/dev/null; fi
    for rep in $(seq $REPS_TEST3); do
        for fragment in off on; do
            # เตรียม: B$ setup_b_lb.sh feature fragment <off|on>
            on_b feature fragment $fragment
            idle_one_core $TEST-$fragment "test=$TEST variant=xdp fragment=$fragment lb_cores=1"
            for dps in $TEST33_DPS; do one_round $fragment $dps; done
        done
    done
    restore                                             # คืน B = xdp (fragment off), C = guarded
}

run_one 3.3 "$@"
