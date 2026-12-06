# AI_HANDOFF — อ่านไฟล์นี้ก่อน

ไฟล์นี้สรุปงานสำหรับ AI ที่จะช่วยทำงานต่อจากชุดทดสอบ 20261018 ของ xdp_lb (Load Balancer บน XDP)
เป็นงานวิทยานิพนธ์ของผู้ใช้ ซึ่งสื่อสารเป็นภาษาไทย ใช้คำศัพท์เทคนิคเป็นภาษาอังกฤษได้
อัปเดตล่าสุด: 2026-10-25 การทดลองทุกข้อของชุดนี้จบแล้ว รวมข้อ 1 ชุด 60 s และข้อ 1.5 (CPU ด้วย perf cycles) เหลืองานวิเคราะห์และเขียน

---

## 1. ลำดับการอ่าน

1. **ไฟล์นี้:** บริบท กติกา และงานที่ค้าง
2. **`README.md`:** หัวข้อ 4A = ข้อ 1 ชุดหลัก (60 s) และ 1.5 / ภาพรวมระบบ วิธีทดลอง สถานะ ผลสรุปทุกข้อพร้อมตัวเลข (หัวข้อ 4 และ 6) และข้อจำกัด 16 ข้อ (หัวข้อ 5)
3. **`00_overview.txt`:** การออกแบบฉบับเต็ม
   - หัวข้อ 5 = นิยาม metric ทุกตัว (HB = มากดี, LB = น้อยดี, NB = ใกล้ค่าที่คาดดี)
   - หัวข้อ 8 = ตารางข้อทดสอบ
   - หัวข้อ 12 = กราฟหลักที่วางแผนไว้
   - หัวข้อ 13 = สมมติฐานและข้อจำกัด
4. **`results/<ข้อ>/report.txt`:** ตารางสรุปของแต่ละข้อ (mean ± CI95)
5. **`data/summary_all.csv`:** ใช้เมื่อต้องคำนวณหรือทำกราฟ
6. **`source/`:** ใช้เมื่อต้องอธิบายกลไกหรือหาสาเหตุ

## 2. โครงสร้างไฟล์

```
AI_HANDOFF.md              ไฟล์นี้
README.md                  ภาพรวมและผลสรุป (ภาษาไทย)
00_overview.txt            การออกแบบการทดลองฉบับเต็ม
data/summary_all.csv       รวม summary.csv ทุกข้อเป็นตารางเดียว (57,338 แถว) คอลัมน์หลักอยู่ในหัวข้อ 3
results/<ข้อ>/             0.1 0.3 1.1-1.4 2.1-2.3 3.0-3.5 3.3-run4 4.1-4.4 pilot4-xdp pilot4-other
                           1.1-60s 1.1-60s-max 1.2-60s 1.3-60s 1.4-60s 1.5  (ข้อ 1 ชุดหลัก 60 s และ 1.5 CPU)
    report.txt             ตารางสรุป (mean±CI95, n, cv%)  "!" = CV > 10%
    summary.csv            ทุก metric ของแต่ละกลุ่ม: mean ci95 n cv
    runs.csv               ค่ารายรอบ (1 แถว = 1 รอบ) ใช้ทำ box plot หรือตรวจรอบแปลก
    env-a/b/c.txt          สภาพเครื่อง (kernel, driver, offload, คิว, เวอร์ชันเครื่องมือ)
    ISSUE.txt              (3.3, 3.3-run4) ปัญหาค้าง
    3.3-hping3-evidence.txt  บรรทัดสรุปที่ hping3 พิมพ์เองทุกรอบ
    c0.tsv                 (1.2) C0 ที่ใช้คำนวณระดับภาระ
results/chain4-a.log chain4-b.log   เวลาเริ่มและจบของแต่ละก้อนของข้อ 4 (เวลา UTC; เวลาไทย = +7)
replaced/                  ข้อมูลที่ถูกแทน (3.3 run 1-2 ที่มีรอบผิดปกติ, รอบ 1.1 ที่ fib_failed)
source/                    snapshot ของโค้ด ณ 2026-10-25 (รวม tcase/1.5.sh และ report.py ฉบับที่คำนวณ perf cycles)
    xdp_lb.c               โปรแกรม XDP บน B (parse, หา VIP, conn_map, เลือก backend ecmp/awfd, fragment, PMTU, ห่อ IPIP)
    xdp_lb_awfd.c          daemon บน B: คำนวณน้ำหนัก AWFD ทุก 500 ms ลง awfd_map (--static = wcmp)
    xdp_lb_agent.c         agent บน C ต่อ backend: อ่าน cpu.stat และ cpu.max ของ cgroup ตอบ U และ C ให้ daemon
    xdp_lb_deencap.c       XDP บน C: ถอด IPIP ก่อนส่งให้ backend
    xdp_lb_ctl.c xdp_lb_conf.c xdp_lb_common.h Makefile
    load_aware/DESIGN.md   การออกแบบ AWFD (อิงบทความ Spotlight) และตัวตรวจ xdp_lb_awfd_check.c
    monitor/               ไฟล์ตั้งค่า Prometheus + Grafana + node_exporter และ dashboard ที่ใช้ในข้อ 1.5 (ไม่มีรหัสจริง)
    Perf_t/                สคริปต์ทดสอบ: setup_{a_client,b_lb,c_server}.sh, perf_env.sh, report.py (คำนวณทุก metric),
                           run_tests.sh, tcase/<ข้อ>.sh (ขั้นตอนต่อรอบของแต่ละข้อ) และ tcase/run_lib.sh
```

ไฟล์ดิบรายรอบ (.meta .client .a0/.b0/.c0, .ts รายวินาทีของ 4.4, cpu json, pcap) ไม่ได้อยู่ในชุดนี้ เพราะขนาดใหญ่ ถ้าต้องใช้ให้ขอผู้ใช้

## 3. คอลัมน์หลักของ data/summary_all.csv

| คอลัมน์ | ความหมาย |
|---|---|
| `run` | โฟลเดอร์ผล เช่น 4.2, 3.3-run4, pilot4-xdp |
| `test` | ข้อทดสอบ |
| `case` | id ของกลุ่มรอบ |
| `scenario` / `workload` | สถานการณ์ backend และชนิดภาระ เช่น web-1k |
| `mode` | LB: xdp ipvs nft ipt nginx haproxy none |
| `algo` | อัลกอริทึม: ecmp wcmp awfd4 rr wlc least_conn leastconn |
| `level` | % ของ C0 (50/75/90) หรือ sat |
| `rate` | เป้า req/s หรือ pps |
| `metric` / `mean` / `ci95` / `n` / `cv` | ชื่อ metric, ค่าเฉลี่ย, ครึ่งความกว้างของ CI95 (t, n−1), จำนวนรอบ, CV (สัดส่วน ไม่ใช่ %) |

คอลัมน์ที่เหลือเป็นค่าตั้งของรอบ เช่น `b_*` = ค่าตั้งของ B, `pps`, `size`, `frag_pct`, `vips`
นิยามของ metric ทุกตัวอยู่ใน 00_overview.txt หัวข้อ 5 และในฟังก์ชันของ source/Perf_t/report.py

## 4. ระบบโดยย่อ

- **เครื่อง:** 3 เครื่อง (CPU 8 core) ต่อ switch 1 Gbps เส้นเดียว
  - A = client
  - B = LB บน Intel X540 (ixgbe, XDP native)
  - C = backend 3 ตัวใน netns + cgroup
- **xdp และ ipvs:** ห่อ IPIP ไป C แล้วใช้ DSR (backend ตอบ A ตรง)
- **nft, ipt:** NAT ขากลับผ่าน B
- **nginx, haproxy:** proxy บน B
- **ข้อ 4:** backend ใช้ CPU quota รวม 0.9 core (cpu.max, period 10 ms) เพื่อให้ backend เป็นคอขวดก่อนสาย 1G
- **AWFD:** w = floor(m · A / maxA), A = (1 − U) · C ทุก 500 ms
  - wcmp = AWFD แบบ --static (ใช้ A = C)
  - ข้อ 4 ใช้ m = 4

## 5. ผลหลัก (ตัวเลขเต็มอยู่ใน README หัวข้อ 4 และ 6)

- **ข้อ 0.1:** C0 ทุก workload ใช้สายเกิน 90% (link-bound) คอขวดของข้อ 0–3 คือสาย 1G
- **ข้อ 1 (ใช้ชุด 60 s `*-60s` เป็นผลหลัก ชุด 20/40 s เป็น sensitivity check ผลตรงกัน):**
  - 1.1 ตาราง 13 จุด (64/128/512/1024 B × 50k–1M ที่ ≤ 95% ของ pps สูงสุดที่ A ส่งได้): LB ใน kernel ไม่ทิ้ง packet ทุกจุด
  - LB ใน kernel (xdp, ipvs, nft, ipt) ไม่ทิ้ง packet ถึง 1M pps ส่วน nginx ทิ้งตั้งแต่ 500k pps
  - xdp และ ipvs (DSR) ได้ HTTP sat เท่ากับ C0 ขณะที่ nft/ipt ได้น้อยกว่า ~12% และ nginx/haproxy น้อยกว่า ~8.5%
  - CPU ของ LB ใน kernel ต่ำกว่าความละเอียดของ mpstat จึงห้ามสรุปว่าตัวไหนใช้ CPU น้อยกว่ากัน (ใช้ xdp_ns ในข้อ 3 แทน)
  - xdp และ ipvs เพิ่ม p50 น้อยที่สุด (+0.12–0.13 ms ในชุด 60 s)
- **ข้อ 1.5 (CPU ของ B จาก perf cycles หัก idle, เทียบได้ทุก LB):** xdp ใช้ ns/packet น้อยที่สุดทุกจุด เช่น 64 B @500k: xdp 632, nft 1,460, ipt 1,548, ipvs 1,729, nginx 25,892 ns ต้นทุนต่อ packet ลดลงเมื่อ pps สูงขึ้นทุก mode จึงต้องเทียบที่ pps เดียวกัน
- **ข้อ 2:** เวลาเลือก rule ต่อ packet ของ xdp (~615 ns ทั้งโปรแกรม) และ nft (~910 ns) คงที่เมื่อจำนวน VIP เพิ่มถึง 1,000 ส่วน ipt (iptables-legacy) ช้าลงเป็นเส้นตรง ~6.3 ns ต่อ rule (7,138 ns ที่ 1,000 VIP) ขอบเขตการจับเวลาของ xdp กับ nft/ipt ไม่เท่ากัน
- **ข้อ 3:** ต้นทุนแต่ละขั้นของ xdp_lb (xdp_ns)
  - fragment จับคู่ถูกต้องทุกระดับ (frag_miss = 0)
  - xdp_ns เพิ่มจาก ~350 เป็น ~437 ns เมื่อสัดส่วน fragment เพิ่ม
  - PMTU ส่ง ICMP ครบ
  - เมื่อ frag cache ถูกท่วม flow ปกติยังส่งถึง 99.9%
- **ข้อ 4:**
  - ecmp/rr รับได้ ~30% ของ C0 เมื่อ backend ไม่เท่ากัน
  - LB ที่ใช้น้ำหนัก (wlc, least_conn, leastconn) รับได้ ~90%
  - xdp wcmp ดีเมื่อน้ำหนักไม่ถูกปัดเป็น 0
  - xdp awfd4 แย่ที่ load ≥ 75% ทุกสถานการณ์
  - 4.4 ที่ load 50%: xdp wcmp และ awfd4 ดีที่สุด เพราะ agent อ่าน quota ใหม่เอง
  - ที่ load สูงกว่านั้น least-connection ดีกว่า

## 6. กติกาเมื่อใช้ข้อมูลนี้

1. **ตัวเลขทุกตัวต้องมาจากไฟล์ในชุดนี้** ห้ามประมาณหรือแต่งเพิ่ม ถ้าไม่มีข้อมูลให้บอกว่าไม่มี
2. **รายงานเป็น mean ± CI95 และ n** เทียบสองกลุ่มด้วยการทับกันของ CI95 ค่าที่ติด `!` (CV > 10%) ให้ระบุว่าแกว่ง
3. **แยกข้อเท็จจริงกับข้อสันนิษฐานให้ชัด** สามเรื่องนี้ยังไม่ได้พิสูจน์:
   - สาเหตุที่ awfd4 แย่ (herding)
   - สาเหตุที่ backend ของ nft/ipt ใช้ CPU ต่อ request น้อยกว่า
   - สาเหตุของรอบผิดปกติใน 3.3
4. **ข้อ 4 เทียบทั้งระบบ ไม่ใช่อัลกอริทึมล้วน** ผลปนกับสถาปัตยกรรม (DSR / NAT / proxy) และ LB ที่ใช้ least-connection ได้น้ำหนักเท่ากับ quota ตั้งแต่เริ่มรอบ (oracle weight)
5. **อย่าใช้ค่าต่อไปนี้ตรง ๆ:**
   - % ของ C0 ที่ sat ของ 4.4 (ช่วงก่อนเปลี่ยน quota แรงกว่า C0 ที่ใช้หาร)
   - b<i>_util ของ 4.4 (คิดเทียบกับ quota หลังเปลี่ยนทั้งรอบ)
   - CPU จาก mpstat (`lb_cores`, `ns_per_fwd_pkt`, `cpu_us_per_req`) ของ LB ใน kernel ให้ใช้ `lb_perf` / `perf_ns_per_fwd_pkt` ของ 1.5 แทน
6. **รอบที่ invalid=rate ใน 3.3 และ 3.4 ไม่ได้ถูกตัด** เพราะรายงานเป็น x/y/z (hping3 ยิงไม่ถึงเป้า) ส่วนข้อ 4 มีรอบที่ได้ req/s ไม่ถึงเป้าเฉพาะชุดที่ backend ล้น ซึ่งเป็นผลการวัด
7. **xdp กับ LB อื่นวัดคนละช่วงเวลา** (ลด reset การ์ดของ B) ให้ระบุเป็นข้อจำกัด
8. **ใช้ผล 3.3 จาก `results/3.3` (run 3)** ส่วน `results/3.3-run4` เป็นการยืนยันซ้ำ
9. **ข้อ 1.5 จุด xdp 64 B @1M rep 1–3 รันใหม่หลังตั้ง ARP ของ C บน B เป็นถาวร** (รอบเดิม fib_failed) ตอนนี้ n = 5 ให้ระบุเรื่องนี้ทุกครั้งที่ใช้ตัวเลขของจุดนี้
10. **ข้อ 1 ชุด 60 s รันในสภาพเครื่องที่ผู้ใช้อื่นเปลี่ยนบางอย่าง** (README หัวข้อ 5 ข้อ 18) ให้ระบุเป็นข้อจำกัด

## 7. ปัญหาค้างและงานที่ทำต่อได้

| เรื่อง | สถานะ | ข้อมูลที่เกี่ยวข้อง |
|---|---|---|
| awfd4 ใช้ backend ได้แค่ ~78% และถูก throttle ~42% แม้ backend เท่ากัน (4.1) | สันนิษฐานว่าเป็น herding: น้ำหนักจำนวนเต็ม 0–4 กระโดดเมื่อ U สูง ยังไม่พิสูจน์ | source/xdp_lb_awfd.c, xdp_lb_agent.c, load_aware/DESIGN.md, results/4.x |
| xdp wcmp m = 4 ให้น้ำหนัก 0 แก่ backend ที่ quota ต่ำกว่า 1/4 ของตัวใหญ่สุด (4.2) | เป็นผลของสูตร | README หัวข้อ 6 |
| 3.3: 3 จาก 200 รอบ frag_hit ≈ 0 ทั้งรอบ (ทั้งหมดใน run 1–2 ก่อน B รีบูต) | ไม่รู้สาเหตุ run 3–4 ปกติ 100/100 | results/3.3/ISSUE.txt, replaced/3.3-run1, 3.3-run2 |
| backend ของ nft/ipt ใช้ CPU ต่อ request น้อยกว่า ~6% (4.1) | ยังไม่ได้ตรวจ | results/4.1 (b<i>_util ที่ load เดียวกัน) |
| xdp 64 B @1M: B เสีย neighbor ของ C (fib_failed) 5/25 รอบ ทุกครั้งที่จุดนี้ | ตั้ง ARP ถาวรแล้วหาย (3/3 รอบผ่าน) จึงยืนยันว่าเป็นเรื่อง ARP กลไกที่ทำให้หายตอน 1M ยังเป็นข้อสันนิษฐาน (C ทิ้ง ARP ตอนรับไม่ไหว และ xdp_lb ไม่มีทางถาม ARP เอง) | README หัวข้อ 5 ข้อ 17, replaced/1.1-60s-r3-fib_failed, results/1.5/runs.csv |
| ns/packet ลดลงเมื่อ pps สูง (1.5) | สันนิษฐานว่าเป็น interrupt moderation / NAPI batching | results/1.5 |
| กราฟตาม 00_overview หัวข้อ 12 + กราฟ CPU ของ 1.5 | ยังไม่ได้ทำ | data/summary_all.csv, results/*/runs.csv |
| เขียนบทผลการทดลองและอภิปราย | ยังไม่ได้ทำ | README หัวข้อ 4–6 |

## 8. สิ่งที่ไม่ได้อยู่ในชุดนี้

- ไฟล์ดิบรายรอบ, pcap ของ 3.3 run 3/4 (~2 GB ต่อไฟล์) และผลชุดเก่าก่อน 20261018
- ข้อมูลการเข้าถึงเครื่อง lab (รหัสผ่าน, IP เครือข่ายคณะ) ซึ่งตั้งใจไม่ใส่
- ถ้าต้องการรันทดสอบเพิ่ม ต้องให้ผู้ใช้สั่งและดูแลเครื่องเอง: ห้าม reboot เครื่อง lab และการ์ดของ B เสี่ยงหลุดเมื่อ reset
