#!/bin/bash
# ข้อ 4.0  baseline ของข้อ 4: ยิงตรงไป backend ไม่ผ่าน LB
#
# เป้าหมาย  เส้นอ้างอิงของข้อ 4 ที่ load เดียวกัน (50 75 90% ของ C0) โดยไม่มีต้นทุนของ LB
#           B1 fit    แบ่ง rate และ connection ตามความสามารถ (quota) พอดี = กรณีดีที่สุดที่เป็นไปได้
#           B2 equal  แบ่งเท่ากัน 3 ส่วน = ไม่สนความสามารถ (backend ที่ช้าล้น)  1-1-1 เท่ากับ fit จึงไม่รันซ้ำ
#                     4.4: แบ่งเท่ากันตลอดรอบ quota 1-1-1 → 1-1-0.5 ที่ 1/3 ของรอบ (60 s)
#           B3 single sat ไป backend ตัวเดียวที่ quota 40% 20% 10% = ความสามารถจริงต่อ quota (ตรวจอัตราส่วน 1 : 0.5 : 0.25)
# factor    scenario = 1-1-1 1-1-0.5 1-0.5-0.5 1-0.5-0.25 (1 ส่วน = quota 40%)  ×  split = fit, equal  ×  load = TEST4_LEVELS
# คงที่     ไม่มี LB (B ไม่อยู่ในเส้นทาง), web-1k wrk2 128 connection, 40 s (4.4 60 s), 10 rep
# ผล        results/<ชุด>/<ข้อ>/<id>-r<rep>.{meta,client,a0,a1,b0,b1,c0,c1,cpu-{a,b,c}.json.gz} (+ .ts ของ 4.4)  และ report.txt
# รัน       sudo ./tcase/4.0.sh  |  ./tcase/4.0.sh plan  |  ./tcase/4.0.sh report [dir]
#           ปรับค่าผ่าน env เช่น REPS=1 HTTP_DURATION=5 RUN_DIR=results/x sudo -E ./tcase/4.0.sh  (RESUME=1 ข้ามรอบที่เสร็จแล้ว)
# ต้องมีก่อน C0 ของทุก scenario ใน results/<ชุด>/0.3 (tcase/0.3.sh)
#
# ===== การตั้งเครื่องของข้อนี้ =====
# B ไม่แตะ, C mode direct และ quota ของ scenario เหมือนข้อ 0.3  ดู tcase/0.3.sh
#
# --- A: B1 fit  (ตัวอย่าง 1-1-0.5 ที่ rate R: backend 1 2 3 ได้ R×40/100 R×40/100 R×20/100  connection 51 51 25) ---
#   wrk2 -t 2 -c 51 -d 40s -R <R×0.4> --latency http://$(backend_ip 1):$VPORT/f1k &   # backend 2 เหมือนกัน
#   wrk2 -t 2 -c 25 -d 40s -R <R×0.2> --latency http://$(backend_ip 3):$VPORT/f1k &   wait
#
# --- A: B2 equal  เหมือน B1 แต่ rate R/3 และ connection 42 43 43 ทุกตัว ---
#
# --- A: B3 single  (C$ setup_c_server.sh quota <q>% <q>% <q>%) ---
#   wrk2 -t 4 -c 128 -d 40s -R 2000000 --latency http://$(backend_ip 1):$VPORT/f1k
#
# ===== ขั้นตอน =====
# shellcheck disable=SC2086,SC2034   # แยกคำโดยตั้งใจ, rep ใช้ใน run_lib.sh
TEST40_SINGLE=${TEST40_SINGLE:-"40 20 10"}  # quota (%) ของ B3
# shellcheck source=run_lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/run_lib.sh"

# split ของ scenario: quota เท่ากันทุกตัว = fit อย่างเดียว (equal ได้ผลเดียวกัน)
splits_of() { if [ $(tr ' ' '\n' <<< "${QUOTA[$1]}" | sort -u | wc -l) = 1 ]; then echo fit; else echo fit equal; fi; }

# ยิงตรงไป backend 3 ตัวที่ <rate>  fit = น้ำหนักตาม quota ของ <scenario> (quota เท่ากัน = แบ่งเท่ากัน 42/43/43)
split_direct() {
    if [ $2 = fit ] && [ "$(splits_of $1)" = "fit equal" ]; then direct3 web-1k $3 "${QUOTA[$1]//%/}"; else direct3 web-1k $3; fi
}

# หนึ่งรอบของ B1/B2: web-1k open-loop ที่ <level> ของ C0(<scenario>) แบ่งแบบ <split>
one_round() {
    local scenario=$1 split=$2 level=$3 r0 r1 i
    # เตรียม: quota ของ scenario นี้
    on_c quota ${QUOTA[$scenario]} >/dev/null
    round_begin $TEST-$scenario-$split-web-1k-${level%:*} $HTTP_DURATION "test=$TEST baseline=$split scenario=$scenario \
workload=web-1k $(level_meta $scenario web-1k $level)" || return 0
    # ขั้นที่ 1  B ไม่อยู่ในเส้นทาง ไม่แตะ B (B_OFF_PATH) แล้วรอ SETTLE
    reset_b
    # ขั้นที่ 2  อ่านค่าก่อนยิง: request ที่ nginx ของ backend แต่ละตัวตอบไปแล้ว
    r0=$(cmd c "$C_REQUESTS")
    # ขั้นที่ 3  เก็บตัวนับก่อนยิง แล้วเริ่ม mpstat
    read_counters 0
    cpu_begin
    # ขั้นที่ 4  ยิง: wrk2 3 ชุดพร้อมกัน ชุดละ backend  rate และ connection แบ่งแบบ <split>  40 s
    traffic split_direct $scenario $split ${level#*:}
    # ขั้นที่ 5  หยุด mpstat  เก็บตัวนับหลังยิง  ตรวจ rate
    cpu_end
    read_counters 1
    round_end
    # ขั้นที่ 6  อ่านค่าหลังยิงแล้วแสดง: request ต่อ backend
    r1=$(cmd c "$C_REQUESTS")
    for i in 1 2 3; do delta "C backend $i requests" "$(field b$i <<< "$r0")" "$(field b$i <<< "$r1")"; done
}

# หนึ่งรอบของ B2 แบบ 4.4: แบ่งเท่ากัน 60 s  quota 1-1-1 → 1-1-0.5 ที่ 1/3 ของรอบ  rate ตาม C0(1-1-0.5)
dynamic_round() {
    local level=$1 HTTP_DURATION=$HTTP_DURATION_DYNAMIC
    on_c quota ${QUOTA[1-1-1]} >/dev/null
    round_begin $TEST-dynamic-equal-web-1k-${level%:*} $HTTP_DURATION "test=$TEST baseline=equal scenario=dynamic \
workload=web-1k $(level_meta 1-1-0.5 web-1k $level)" || return 0
    reset_b
    read_counters 0
    cpu_begin
    # sampler บน C ทุก 1 s (.ts) และเปลี่ยน quota ที่ 1/3 ของรอบ แล้วยิงแบ่งเท่ากัน
    traffic dynamic direct3 web-1k ${level#*:}
    cpu_end
    read_counters 1
    round_end
}

# หนึ่งรอบของ B3: sat ไป backend 1 ตัวเดียวที่ quota <q>%
single() { http $(backend_ip 1) 1k sat $CONNS; }
single_round() {
    local quota=$1
    on_c quota "$quota% $quota% $quota%" >/dev/null
    round_begin $TEST-single-$quota $HTTP_DURATION "test=$TEST baseline=single quota_pct=$quota workload=web-1k \
level=sat $(http_meta)" || return 0
    reset_b
    read_counters 0
    cpu_begin
    traffic single
    cpu_end
    read_counters 1
    round_end
}

t4_0() {
    local scenario split level quota B_OFF_PATH=1
    for scenario in $TEST4_SCENARIOS; do need_c0 $scenario web-1k; done
    # เตรียม: B ไม่มี LB, C ให้ A ยิงตรงไป backend ได้
    on_c mode direct
    for rep in $(seq $REPS_HTTP); do
        for scenario in $TEST4_SCENARIOS; do
            for split in $(splits_of $scenario); do
                for level in $(levels $scenario web-1k "$TEST4_LEVELS"); do one_round $scenario $split $level; done
            done
        done
        for level in $(levels 1-1-0.5 web-1k "$TEST4_LEVELS"); do dynamic_round $level; done
        for quota in $TEST40_SINGLE; do single_round $quota; done
    done
    restore
}

run_one 4.0 "$@"
