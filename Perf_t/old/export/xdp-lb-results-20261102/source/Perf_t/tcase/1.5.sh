#!/bin/bash
# ข้อ 1.5  UDP: CPU ของ B ต่อ packet วัดด้วย perf cycles (แฟร์กับ LB ใน kernel)
#
# เป้าหมาย  cycle/ns ของ CPU ที่ B ใช้ต่อ packet ทุก LB ด้วยกติกาเดียวกัน  mpstat (/proc/stat) นับ softirq ไม่ครบ
#           เพราะ kernel ของ B ไม่มี CONFIG_IRQ_TIME_ACCOUNTING  จึงอ่านตัวนับ cycle ของ CPU (unhalted) ทุก core แทน
# factor    mode = xdp ipvs nft ipt nginx (haproxy ไม่รองรับ UDP)
#           13 จุด (ขนาด:pps) จาก probe ของ 1.1 (≤ 95% ของ pps สูงสุดที่ A ส่งได้): 64 B × 50k-1M, 128 B × 50k-500k,
#           512 และ 1024 B × 50k 100k   เปลี่ยนได้ด้วย UDP_POINTS="<size>:<pps> ..."
# คงที่     UDP ไป VIP:8080 flow EST 1,000 tuple, pktgen 2 thread, ยิง 60 s แล้วพัก 10 s, รอบ idle 60 s ต่อ mode ต่อ rep,
#           5 rep, bpf_stats ปิด
# ต้องมีก่อน node_exporter บน B (/opt/monitor/monitor.sh start บน A)  ดูกราฟสดได้ใน Grafana dashboard lb-cpu
# ผล        results/<ชุด>/<ข้อ>/<id>-r<rep>.{meta,client,a0,a1,b0,b1,c0,c1,p0,p1,cpu-{a,b,c}.json.gz}  และ report.txt
#           .p0 .p1 = เวลา, ผลรวม cycle ทุก core และความถี่ของ B ก่อน/หลังยิง (จาก node_exporter perf collector)
# รัน       sudo ./tcase/1.5.sh  |  ./tcase/1.5.sh plan  |  ./tcase/1.5.sh report [dir]
#           ปรับค่าผ่าน env เช่น REPS=1 DURATION=5 RUN_DIR=results/x sudo -E ./tcase/1.5.sh  (RESUME=1 ข้ามรอบที่เสร็จแล้ว)
#
# ===== การตั้งเครื่องของข้อนี้ =====
# เหมือนข้อ 1.1 ทุกบล็อก (B: mode xdp ipvs nft ipt nginx, C: mode guarded/nat, quota 100%)  ดู tcase/1.1.sh
#
# --- A: อ่าน cycle ของ B หนึ่งครั้ง (ก่อนและหลังยิง) ---
#   curl -s http://192.168.100.20:9100/metrics | grep -E '^node_perf_cpucycles_total|^node_cpu_scaling_frequency_hertz'
#
# --- A: ยิงหนึ่งรอบด้วย pktgen  (ตัวอย่าง 64 B 100k pps 60 s flow EST) ---
#   เหมือนบล็อกเดียวกันใน tcase/1.1.sh
#
# ===== ขั้นตอน =====
# shellcheck disable=SC2086,SC2034   # แยกคำโดยตั้งใจ, rep ใช้ใน run_lib.sh
DURATION=${DURATION:-60}
IDLE_DURATION=${IDLE_DURATION:-60}
REPS_UDP=${REPS_UDP:-${REPS:-5}}
TEST1_MODES=${TEST1_MODES:-"xdp ipvs nft ipt nginx"}
UDP_POINTS=${UDP_POINTS:-"64:50000 64:100000 64:250000 64:500000 64:1000000 128:50000 128:100000 128:250000 128:500000
                          512:50000 512:100000 1024:50000 1024:100000"}
TEST15_REST=${TEST15_REST:-10}             # พักหลังยิงแต่ละจุด (s) ให้กราฟเห็นช่วงว่างคั่น
# shellcheck source=run_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/run_lib.sh"

# cycle ของ B ตอนนี้: ผลรวมทุก core และความถี่เฉลี่ย -> <out>.p0 / .p1
perf_snap() {
    curl -s -m 3 http://$LB_IP:9100/metrics | awk -v t=$(date +%s%N) '
        /^node_perf_cpucycles_total/ { c += $2 }
        /^node_cpu_scaling_frequency_hertz/ { f += $2; n++ }
        END { printf "time_ns=%s\ncycles=%.0f\nfreq_hz=%.0f\n", t, c, n ? f / n : 0 }' > "$out.p$1"
}

# packet ที่ B ส่งต่อ: xdp = xdp_redirect ของ xdp_lb_ctl stats, mode อื่น = tx_packets ของ NIC
forwarded() {
    if [ $1 = xdp ]; then cmd b "$B_STATS" | field xdp_redirect; else cmd b "$B_NIC/tx_packets"; fi
}

# รอบ idle: เหมือนรอบยิงแต่ไม่ยิง  ใช้หัก cycle ตอนเครื่องว่างของ mode นี้
idle_perf_round() {
    round_begin $TEST-$1-idle $IDLE_DURATION "kind=idle test=$TEST mode=$1" || return 0
    reset_b
    read_counters 0
    perf_snap 0
    cpu_begin
    traffic sleep $IDLE_DURATION
    cpu_end
    perf_snap 1
    read_counters 1
    round_end
}

# หนึ่งรอบ: UDP <size> B ที่ <pps> ไป VIP 60 s แล้วพัก 10 s
one_round() {
    local mode=$1 size=$2 pps=$3 fwd0 fwd1
    round_begin $TEST-$mode-$size-$pps $(( DURATION + TEST15_REST )) "test=$TEST mode=$mode size=$size pps=$pps \
link_bound=$(( pps * (size + 40) * 8 >= 950000000 )) $(flow_meta est $EST_PORTS)" || return 0
    # ขั้นที่ 1  รีเซ็ต B: โหลด mode เดิมใหม่ให้ map ว่าง + conntrack -F แล้วรอ SETTLE
    reset_b
    # ขั้นที่ 2  เก็บตัวนับก่อนยิงของ A B C (.a0 .b0 .c0) และ cycle ของ B (.p0) แล้วเริ่ม mpstat
    fwd0=$(forwarded $mode)
    read_counters 0
    perf_snap 0
    cpu_begin
    # ขั้นที่ 3  ยิง: pktgen 2 thread  <size> B  <pps> pps  60 s  ไป VIP:8080
    traffic pktgen dst_mac=$LB_MAC dst=$VIP size=$size pps=$pps seconds=$DURATION
    # ขั้นที่ 4  หยุด mpstat  เก็บ cycle (.p1) และตัวนับหลังยิง (.a1 .b1 .c1)  ตรวจว่ายิงได้ ≥ 95% ของเป้า
    cpu_end
    perf_snap 1
    read_counters 1
    round_end
    # ขั้นที่ 5  แสดง packet ที่ B ส่งต่อ แล้วพัก 10 s
    fwd1=$(forwarded $mode)
    delta "B ส่งต่อ" "$fwd0" "$fwd1"
    sleep $TEST15_REST
}

t1_5() {
    local mode point
    [ -n "$PLAN" ] || curl -s -m 3 http://$LB_IP:9100/metrics | grep -q '^node_perf_cpucycles_total' ||
        { echo "ไม่มี node_exporter (perf) บน B  สั่ง /opt/monitor/monitor.sh start บน A ก่อน"; exit 1; }
    for rep in $(seq $REPS_UDP); do
        for mode in $TEST1_MODES; do
            if [ $mode = haproxy ]; then continue; fi       # haproxy ไม่รองรับ UDP
            # เตรียม: B$ setup_b_lb.sh mode <mode>   C$ setup_c_server.sh mode guarded (nft ipt = nat)
            use_mode $mode
            idle_perf_round $mode
            for point in $(printf '%s\n' $UDP_POINTS | awk '!seen[$0]++'); do one_round $mode ${point%:*} ${point#*:}; done
        done
    done
    restore                                             # คืน B = xdp (B_REST_MODE), C = guarded
}

run_one 1.5 "$@"
