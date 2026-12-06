#!/bin/bash
# ข้อ 1.6  UDP: ทุก LB ใช้ CPU ของ B ได้ 1 core เท่ากัน
#
# เป้าหมาย  เทียบ % ของ 1 core และเวลา CPU ต่อ packet ของแต่ละ LB เมื่อทุกตัวมีงบ CPU เท่ากัน (1 core)
#           และ pps สูงสุดต่อ core ที่ loss_lb ≤ 0.1%
# factor    mode = ipvs nft ipt nginx xdp (haproxy ไม่รองรับ UDP  xdp ไว้ท้ายให้ใส่ XDP ครั้งเดียว: ใส่/ถอด = การ์ดของ B reset)
#           pps = TEST16_PPS ที่ 64 B
# คงที่     B: IRQ ทุกคิวของ NIC อยู่ core 0, nginx 1 worker บน core 0 (core เดียวกับ softirq), RPS ปิด
#           xdp = algo ecmp (ไม่มี daemon ของ AWFD)  UDP ไป VIP:8080 flow EST 1,000 tuple, pktgen 2 thread,
#           ยิง 60 s แล้วพัก 10 s, รอบ idle 60 s ต่อ mode ต่อ rep, 5 rep, bpf_stats ปิด
# วัด CPU   perf stat บน B นับ cycles และ ref-cycles ของ CPU 0 และ CPU 4 (thread คู่บน core จริงเดียวกับ CPU 0) ทุก 1 วินาที
#           busy% = ref-cycles ÷ (วินาที × TSC) ไม่ขึ้นกับ turbo  perf และ mpstat อยู่นอก CPU 0 และ 4
#           node_exporter ต้องหยุด (/opt/monitor/monitor.sh stop บน A): scrape ทุกวินาทีวิ่งผ่าน NIC และ core 0 ที่วัดอยู่
# ผล        results/<ชุด>/1.6/<id>-r<rep>.{meta,client,a0,a1,b0,b1,c0,c1,perf.csv,cpu-{a,b,c}.json.gz}  และ report.txt
#           .meta: b_cpu0_busy_pct (เฉลี่ยรายวินาที) _min _max, b_cpu4_busy_pct, b_cpu0_cycles, b_cpu0_busy_s -> runs.csv
#           แถวเดียวกับ loss_lb
# รัน       sudo TEST16_PPS="..." ./tcase/1.6.sh  |  ./tcase/1.6.sh plan | report [dir]
#           ปรับค่าผ่าน env เช่น REPS=1 DURATION=5 RUN_DIR=results/x sudo -E ./tcase/1.6.sh  (RESUME=1 ข้ามรอบที่เสร็จแล้ว)
#
# ===== การตั้งเครื่องของข้อนี้ =====
# เหมือนข้อ 1.1 ทุกบล็อก (B: mode ipvs nft ipt nginx xdp, C: mode guarded/nat, quota 100%)  ดู tcase/1.1.sh
# แล้วหลัง setup_b_lb.sh reset ทุกรอบ:
#
# --- B: ให้ LB ใช้ core 0 core เดียว ---
#   source /root/XDP-Firewall/Perf_t/perf_env.sh
#   for irq in $(awk -v d=$LB_IFACE '$0 ~ d {sub(":", "", $1); print $1}' /proc/interrupts); do
#       echo 0 > /proc/irq/$irq/smp_affinity_list; done
#   cat /sys/class/net/$LB_IFACE/queues/rx-*/rps_cpus          # ต้องเป็น 0 ทุกคิว
#   # mode nginx: reset โหลด nginx ใหม่ด้วย worker_processes auto  เปลี่ยนเป็น 1 worker บน core 0 แล้วเริ่มใหม่
#   sed -i 's/worker_processes auto;/worker_processes 1; worker_cpu_affinity 1;/' /etc/nginx/perf-lb.conf
#   kill $(cat /run/perf-lb-nginx.pid)
#   taskset -c 0 nginx -c /etc/nginx/perf-lb.conf
#
# --- B: จบข้อ  คืน IRQ ของคิว q ไป core q % QUEUES ---
#   source /root/XDP-Firewall/Perf_t/perf_env.sh
#   c=0; for irq in $(awk -v d=$LB_IFACE '$0 ~ d {sub(":", "", $1); print $1}' /proc/interrupts); do
#       echo $((c % QUEUES)) > /proc/irq/$irq/smp_affinity_list; c=$((c + 1)); done
#
# --- B: วัด CPU 0 และ 4 ระหว่างยิง (เริ่มก่อนยิง หยุดด้วย SIGINT หลังยิง) ---
#   turbostat --quiet --show TSC_MHz --interval 1 --num_iterations 1   # อัตราที่ ref-cycles นับ (MHz)
#   taskset -apc 1-3,5-7 $(pgrep -x mpstat)
#   taskset -c 3 perf stat -C 0,4 -A -e cycles,ref-cycles -I 1000 -x, -o /run/perf16.csv
#
# --- A: ยิงหนึ่งรอบด้วย pktgen ---
#   เหมือนบล็อกเดียวกันใน tcase/1.1.sh
#
# ===== ขั้นตอน =====
# shellcheck disable=SC2086,SC2034   # แยกคำโดยตั้งใจ, rep ใช้ใน run_lib.sh
DURATION=${DURATION:-60}
IDLE_DURATION=${IDLE_DURATION:-60}
REPS_UDP=${REPS_UDP:-${REPS:-5}}
TEST1_MODES=${TEST1_MODES:-"ipvs nft ipt nginx xdp"}
TEST16_PPS=${TEST16_PPS:-"100000 200000 300000 400000 500000 600000 700000 800000 900000 1000000"}
TEST16_REST=${TEST16_REST:-10}             # พักหลังยิงแต่ละจุด (s) ให้กราฟเห็นช่วงว่างคั่น
# shellcheck source=run_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/run_lib.sh"

# packet ที่ B ส่งต่อ: xdp = xdp_redirect ของ xdp_lb_ctl stats, mode อื่น = tx_packets ของ NIC
forwarded() {
    if [ $1 = xdp ]; then cmd b "$B_STATS" | field xdp_redirect; else cmd b "$B_NIC/tx_packets"; fi
}

# หนึ่งรอบ: UDP 64 B ที่ <pps> ไป VIP 60 s แล้วพัก 10 s
one_round() {
    local mode=$1 pps=$2 fwd0 fwd1
    round_begin $TEST-$mode-64-$pps $(( DURATION + TEST16_REST )) "test=$TEST mode=$mode size=64 pps=$pps lb_cores=1 \
link_bound=$(( pps * (64 + 40) * 8 >= 950000000 )) $(flow_meta est $EST_PORTS)" || return 0
    # ขั้นที่ 1  รีเซ็ต B แล้วให้ LB ใช้ core 0 core เดียว (ค่าที่ได้จริงลง .meta)
    reset_one_core
    # ขั้นที่ 2  เก็บตัวนับก่อนยิงของ A B C (.a0 .b0 .c0) แล้วเริ่ม mpstat และ perf stat ของ CPU 0 และ 4 บน B
    fwd0=$(forwarded $mode)
    read_counters 0
    cpu_begin
    core0_begin
    # ขั้นที่ 3  ยิง: pktgen 2 thread  64 B  <pps> pps  60 s  ไป VIP:8080
    traffic pktgen dst_mac=$LB_MAC dst=$VIP size=64 pps=$pps seconds=$DURATION
    # ขั้นที่ 4  หยุด perf (.perf.csv สรุปลง .meta) และ mpstat  เก็บตัวนับหลังยิง (.a1 .b1 .c1)  ตรวจว่ายิงได้ ≥ 95% ของเป้า
    core0_end
    cpu_end
    read_counters 1
    round_end
    # ขั้นที่ 5  แสดง packet ที่ B ส่งต่อ และ CPU 0 ต่อ packet แล้วพัก 10 s
    fwd1=$(forwarded $mode)
    delta "B ส่งต่อ" "$fwd0" "$fwd1"
    per_unit0 "packet ที่ส่งต่อ" $(( fwd1 - fwd0 ))
    sleep $TEST16_REST
}

t1_6() {
    local mode pps
    one_core_start
    for rep in $(seq $REPS_UDP); do
        for mode in $TEST1_MODES; do
            if [ $mode = haproxy ]; then continue; fi       # haproxy ไม่รองรับ UDP
            # เตรียม: B$ setup_b_lb.sh mode <mode>   C$ setup_c_server.sh mode guarded (nft ipt = nat)
            use_mode $mode
            idle_one_core $TEST-$mode "test=$TEST mode=$mode lb_cores=1"
            for pps in $TEST16_PPS; do one_round $mode $pps; done
        done
    done
    restore                                             # คืน B = xdp (B_REST_MODE), C = guarded
}

run_one 1.6 "$@"
