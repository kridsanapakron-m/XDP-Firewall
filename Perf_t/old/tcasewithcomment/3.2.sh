#!/bin/bash
# ข้อ 3.2  เปิด fragment handling แล้ว packet ปกติใช้ CPU มากขึ้นไหม
#
# เป้าหมาย  % ของ 1 core ที่ xdp ใช้กับ UDP ปกติ (ไม่มี fragment) เมื่อปิดและเปิด fragment handling
# factor    fragment = off, on  ×  pps = TEST32_PPS (100k ถึง 1M ขั้นละ 100k)
# คงที่     mode xdp (algo ecmp ไม่มี daemon), B ใช้ core 0 core เดียวแบบข้อ 1.6 (IRQ ทุกคิวอยู่ core 0), UDP 64 B ไป VIP:8080 flow EST 1,000 tuple,
#           pktgen 2 thread, ยิง 60 s แล้วพัก 10 s, รอบ idle 60 s ต่อ fragment ต่อ rep, 10 rep, bpf_stats ปิด
# วัด CPU   perf stat ของ CPU 0 และ 4 ทุก 1 วินาที: % ของ core 0 = ref-cycles ÷ (วินาที × TSC)  node_exporter ต้องหยุด
#           ชุดที่ B ใช้ทุก core (2026-10-30) เก็บไว้ที่ results/<ชุด>/3.2-allcore
# ผล        results/<ชุด>/3.2/<id>-r<rep>.{meta,client,a0,a1,b0,b1,c0,c1,perf.csv,cpu-{a,b,c}.json.gz}  และ report.txt
# รัน       sudo ./tcase/3.2.sh  |  ./tcase/3.2.sh plan  |  ./tcase/3.2.sh report [dir]
#           ปรับค่าผ่าน env เช่น REPS=1 DURATION=5 RUN_DIR=results/x sudo -E ./tcase/3.2.sh  (RESUME=1 ข้ามรอบที่เสร็จแล้ว)
# แทนข้อ 3.2 เดิม (เปิด fragment handling วัด xdp_ns ด้วย bpf_stats ที่ 100k 500k)  ลบเมื่อ 2026-10-29
#
# ===== การตั้งเครื่องของข้อนี้ =====
# B mode xdp, C mode guarded quota 100% เหมือนข้อ 1.1  B ใช้ core 0 เหมือนข้อ 1.6  ดู tcase/1.1.sh 1.6.sh
#
# --- B: ปิด/เปิด fragment handling  (B$ setup_b_lb.sh feature fragment off|on)  ตั้งกลับทุกครั้งที่ reset ---
#   source /root/XDP-Firewall/Perf_t/perf_env.sh
#   $REPO/xdp_lb_ctl fragment off                  # หรือ on
#
# --- A: ยิงหนึ่งรอบด้วย pktgen ---
#   เหมือนบล็อกเดียวกันใน tcase/1.1.sh
#
# ===== ขั้นตอน =====
# shellcheck disable=SC2086,SC2034   # แยกคำโดยตั้งใจ, rep ใช้ใน run_lib.sh
DURATION=${DURATION:-60}
IDLE_DURATION=${IDLE_DURATION:-60}
REPS_TEST3=${REPS_TEST3:-${REPS:-10}}
TEST32_PPS=${TEST32_PPS:-"100000 200000 300000 400000 500000 600000 700000 800000 900000 1000000"}
TEST3_REST=${TEST3_REST:-10}               # พักหลังยิงแต่ละจุด (s)
# shellcheck source=run_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/run_lib.sh"

# หนึ่งรอบ: UDP 64 B ที่ <pps> ไป VIP 60 s แล้วพัก 10 s
one_round() {
    local fragment=$1 pps=$2 fwd0 fwd1
    round_begin $TEST-$fragment-64-$pps $(( DURATION + TEST3_REST )) "test=$TEST variant=xdp fragment=$fragment lb_cores=1 \
size=64 pps=$pps $(flow_meta est $EST_PORTS)" || return 0
    # ขั้นที่ 1  รีเซ็ต B (fragment ตามที่ตั้งไว้) แล้วให้ xdp ใช้ core 0 core เดียว
    reset_one_core
    # ขั้นที่ 2  เก็บตัวนับก่อนยิงของ A B C แล้วเริ่ม mpstat และ perf stat ของ CPU 0 และ 4
    fwd0=$(cmd b "$B_STATS" | field xdp_redirect)
    read_counters 0
    cpu_begin
    core0_begin
    # ขั้นที่ 3  ยิง: pktgen 2 thread  64 B  <pps> pps  60 s  ไป VIP:8080
    traffic pktgen dst_mac=$LB_MAC dst=$VIP size=64 pps=$pps seconds=$DURATION
    # ขั้นที่ 4  หยุด perf (สรุปลง .meta) และ mpstat  เก็บตัวนับหลังยิง  ตรวจว่ายิงได้ ≥ 95% ของเป้า
    core0_end
    cpu_end
    read_counters 1
    round_end
    # ขั้นที่ 5  แสดง packet ที่ B ส่งต่อ และ CPU ต่อ packet แล้วพัก 10 s
    fwd1=$(cmd b "$B_STATS" | field xdp_redirect)
    delta "B ส่งต่อ" "$fwd0" "$fwd1"
    per_unit0 packet $(( fwd1 - fwd0 ))
    sleep $TEST3_REST
}

t3_2() {
    local fragment pps
    one_core_start
    # เตรียม: C$ setup_c_server.sh mode guarded + quota 100%   B$ setup_b_lb.sh mode xdp
    on_c mode guarded
    on_c quota ${QUOTA[equal]} >/dev/null
    on_b mode xdp >/dev/null
    for rep in $(seq $REPS_TEST3); do
        for fragment in off on; do
            # เตรียม: B$ setup_b_lb.sh feature fragment <off|on>
            on_b feature fragment $fragment
            idle_one_core $TEST-$fragment "test=$TEST variant=xdp fragment=$fragment lb_cores=1"
            for pps in $TEST32_PPS; do one_round $fragment $pps; done
        done
    done
    restore                                             # คืน B = xdp (fragment off), C = guarded
}

run_one 3.2 "$@"
