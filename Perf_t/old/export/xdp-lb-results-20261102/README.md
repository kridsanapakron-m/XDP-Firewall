# ผลการทดลอง xdp_lb — ชุด 20261018 (อัปเดต 2026-11-02)

ชุดนี้รวมผลการทดลองของวิทยานิพนธ์ xdp_lb (Load Balancer บน XDP) เพื่อส่งให้ AI ทำ**กราฟและตารางผลการทดลอง**
ผู้ใช้สื่อสารเป็นภาษาไทย ใช้คำศัพท์เทคนิคเป็นภาษาอังกฤษได้

ป้ายกำกับแต่ละการทดลอง
- **[ใหม่]**: ออกแบบหรือรันใหม่ตามคำแนะนำของอาจารย์ (28 ต.ค. ถึง 1 พ.ย. 2026) **ใช้เป็นผลหลัก**
- **[เดิม]**: ชุดเดิมที่ยังใช้ได้ (18 ถึง 25 ต.ค. 2026)
- **[เดิม — ถูกแทนแล้ว]**: เก็บไว้อ้างอิงเท่านั้น ไม่ต้องทำกราฟ

---

## 1. หลักการนำเสนอ (คำแนะนำของอาจารย์ ใช้กับทุกกราฟ)
1. **หนึ่งกราฟ ตอบหนึ่งคำถาม:** แสดงเฉพาะสิ่งที่เกี่ยวกับหัวข้อนั้น
2. **ระดับบนแกน x ห่างเท่ากัน:** เช่น 100k, 200k, … 1M
3. **ตัวเลขบนกราฟและในตารางเป็นจำนวนเต็ม:** ทศนิยมเก็บไว้ใน CSV
4. **ไม่ปน traffic หลายแบบในกราฟเดียว**
5. **เทียบ CPU ต้องบอกจำนวน core ที่ใช้เสมอ:** ข้อ 1.6 จำกัดทุก LB ไว้ที่ 1 core
6. **ข้อ 4 แสดง scenario เป็นอัตราส่วนความสามารถของ backend:** เช่น "1 : 1 : 0.5" ไม่ใช่ % quota
7. **ใส่ error bar = CI95** (คอลัมน์ `*_ci95`) และบอก n (จำนวน rep) ใต้กราฟ

## 2. ระบบที่ทดสอบ (สรุป)
```
A client (pktgen / tcpreplay / wrk2) ──► B load balancer ──IPIP──► C backend 3 ตัว (netns + cgroup CPU quota)
                                         xdp_lb หรือ ipvs / nft / ipt / nginx / haproxy
ขากลับ: backend ──► A โดยตรง (DSR) สำหรับ xdp และ ipvs   nft / ipt / nginx / haproxy ขากลับผ่าน B
```
- **B:** CPU 8 thread (i7-4790, 4 core จริง), การ์ด X540 1 Gbit/s 8 คิว
- **C:** การ์ด e1000e คิวเดียว (ดูข้อจำกัดในหัวข้อ 7)
- **LB ที่เทียบ:** xdp (xdp_lb ของงานนี้), ipvs, nft, ipt (iptables-legacy), nginx, haproxy (haproxy รองรับเฉพาะ TCP)

## 3. โครงสร้างไฟล์
```
README.md                     ไฟล์นี้
00_overview.txt               การออกแบบการทดลองฉบับเต็ม (นิยาม metric หัวข้อ 5, ตารางข้อทดสอบหัวข้อ 8, ข้อจำกัดหัวข้อ 13)
data/                         ตารางพร้อมทำกราฟของการทดลองใหม่: 1 แถว = 1 จุดบนกราฟ (ค่าเฉลี่ยทุก rep + CI95)
  1.6_cpu_one_core.csv
  3.2_fragment_off_on_plain_udp.csv   3.3_fragment_only_off_on.csv   3.5_fragments_per_datagram.csv
  4.0_baseline_no_lb.csv   4.1_algorithms.csv … 4.5_algorithms.csv   0.3_c0.tsv
  summary_all.csv             summary.csv ของทุกโฟลเดอร์รวมกัน (คอลัมน์ run, status = new / old / old-replaced)
results/<โฟลเดอร์>/           ต่อการทดลอง: report.txt (ตาราง mean±CI95), summary.csv (ทุก metric),
                              runs.csv (1 แถว = 1 รอบ ใช้ทำ box plot), env-*.txt (สภาพเครื่อง), *.log (เวลาที่รัน)
replaced/                     รอบที่ถูกแทนเพราะ fib_failed (B ทำ neighbor ของ C หาย)
source/                       snapshot ของโค้ด (xdp_lb*.c และสคริปต์ทดสอบใน Perf_t/)
```
ไฟล์ดิบรายรอบ (.meta, .client, perf รายวินาที, pcap) ไม่ได้รวมไว้เพราะขนาดใหญ่ ถ้าต้องใช้ให้ขอผู้ใช้

## 4. สารบัญการทดลอง
| ข้อ | ป้าย | โฟลเดอร์ | คำถาม |
|---|---|---|---|
| 1.6 | **[ใหม่]** | `1.6` | ทุก LB ใช้ CPU 1 core เท่ากัน ใครใช้ CPU เท่าไร และรับได้กี่ pps |
| 3.2 | **[ใหม่]** | `3.2` | เปิด fragment handling แล้ว packet ปกติใช้ CPU มากขึ้นไหม |
| 3.3 | **[ใหม่]** | `3.3` | ส่ง fragment อย่างเดียว ปิด/เปิด fragment handling แล้วถึง backend ไหม และใช้ CPU เท่าไร |
| 3.5 | **[ใหม่]** | `3.5` | datagram ถูกแบ่งกี่ชิ้น มีผลต่อเวลาต่อ packet / ต่อ datagram อย่างไร |
| 0.3 | **[ใหม่]** | `0.3` | C0 = ความสามารถรวมของ backend 3 ตัว ต่อ scenario ของข้อ 4 (ใช้กำหนดระดับ load) |
| 4.0 | **[ใหม่]** | `4.0-run1` | baseline ไม่ผ่าน LB: แบ่งงานพอดี / แบ่งเท่ากัน / backend ตัวเดียว |
| 4.1–4.5 | **[ใหม่]** | `4.1-run1` … `4.5-run1` | อัลกอริทึมเลือก backend 9 แบบ เมื่อ backend แรงเท่ากัน / ไม่เท่ากัน / เปลี่ยนกลางรอบ |
| 4.0–4.5 run2 | **[ใหม่ — รอการทดลอง]** | – (ยังไม่มีข้อมูล) | ข้อ 4 ซ้ำที่ load 50 / 60 / 70 / 80% ของ C0 |
| 0.1 | [เดิม] | `0.1` | C0 ของ workload ต่างๆ (quota 100%) |
| 1.1 | [เดิม] | `1.1-60s`, `1.1-60s-max` | UDP: CPU ของ B ต่อ packet และ loss (ทุก core) |
| 1.2 | [เดิม] | `1.2-60s` | HTTP 1 KB: CPU ต่อ request |
| 1.3 | [เดิม] | `1.3-60s` | TCP stream: CPU ต่อ Gbit/s |
| 1.4 | [เดิม] | `1.4-60s` | latency ที่ LB เพิ่ม (Δp50 / Δp99) |
| 1.5 | [เดิม] | `1.5` | CPU ของ B ต่อ packet ด้วย perf cycles (ทุก core) |
| 1.1–1.4 (20/40 s) | [เดิม] | `1.1` … `1.4` | ชุดแรก รอบสั้นกว่า (sensitivity check ของ 1.x-60s) |
| 2.1–2.3 | [เดิม] | `2.1` `2.2` `2.3` | เวลาเลือก rule ต่อ packet เมื่อจำนวน VIP เพิ่ม (xdp / nft / ipt) |
| 3.0–3.1 | [เดิม] | `3.0` `3.1` | ต้นทุนต่อ packet ทีละขั้นของ xdp_lb (bpf_stats) |
| 3.4 | [เดิม] | `3.4` | PMTU: packet DF ที่ใหญ่เกิน ได้ ICMP frag-needed ไหม |
| 3.2 / 3.3 / 3.5 เดิม | [เดิม — ถูกแทนแล้ว] | `removed-3.2` `removed-3.3` `removed-3.3-run4` `removed-3.5` `replaced-3.3-run1/2` | fragment ปนกับ UDP ปกติ, frag cache ถูก flood (ระดับไม่เท่ากัน traffic ปนกัน) |
| ข้อ 4 เดิม | [เดิม — ถูกแทนแล้ว] | `q30-0.3` `q30-4.1` … `q30-4.4` `pilot4-*` | quota 30/30/30, 60/20/10, 40/40/10 (อ่านยาก จึงเปลี่ยนเป็นอัตราส่วน) |

---

## 5. การทดลองใหม่ [ใหม่]

### 5.1 ข้อ 1.6 — UDP ที่ทุก LB ใช้ CPU 1 core เท่ากัน  `data/1.6_cpu_one_core.csv`
- **ทำไมต้องมี:** อาจารย์ชี้ว่ากราฟ "% CPU ของ 8 core" กับ "ns ต่อ packet" เดิมไม่แฟร์ เพราะแต่ละ LB ใช้จำนวน core ไม่เท่ากัน ข้อนี้จึงจำกัดทุก LB ไว้ที่ core 0 core เดียว
- **วัดอะไร:** % เวลาทำงานของ core 0 (`b_cpu0_busy_pct`, perf stat ref-cycles เฉลี่ยรายวินาที ไม่ขึ้นกับ turbo) เทียบกับ packet loss ที่ B (`loss_lb`)
- **ตั้งค่า:**
  - mode = xdp, ipvs, nft, ipt, nginx
  - UDP 64 B ที่ 100k ถึง 1M pps ขั้นละ 100k (nginx เพิ่ม 10k ถึง 90k ขั้นละ 10k)
  - 60 s, 10 rep
  - IRQ ทุกคิวอยู่ core 0, nginx 1 worker บน core 0, thread คู่ (CPU 4) ว่าง (`b_cpu4_busy_pct` ≈ 0)
- **กราฟที่ควรทำ**
  1. **% CPU ของ 1 core เทียบ pps:** แกน x = `pps`, แกน y = `b_cpu0_busy_pct` (0 ถึง 100), 1 เส้นต่อ LB
  2. **loss เทียบ pps:** แกน x = `pps`, แกน y = `loss_lb` (%), 1 เส้นต่อ LB (วางคู่กับกราฟ 1 จะเห็นว่าพอ CPU เต็ม loss พุ่ง)
  3. **pps สูงสุดที่ loss ≤ 0.1% (แท่งต่อ LB):** xdp ≥ 1M (ติดสาย/A ไม่ใช่ CPU), nft 700k, ipvs 600k, ipt 600k, nginx 60k
  4. (เสริม) **ns หรือ cycles ต่อ packet ที่ส่งต่อ:** แกน x = pps ใช้เฉพาะจุดที่ loss ≤ 0.1% (`ns_per_fwd_pkt`, `cycles_per_fwd_pkt`)
- **ผลหลัก:**
  - ที่ 600k pps xdp ใช้ core 42% ส่วน ipvs/nft/ipt ใช้ 78% ถึง 81%
  - kernel LB ไม่เสียเลยจนใช้ CPU ประมาณ 81% แล้วพังทันที (CPU 99%, loss 40% ถึง 67%, livelock)
  - nginx เต็ม core ที่ประมาณ 70k และเมื่อเกินความสามารถ ส่งต่อได้น้อยลงเรื่อยๆ (70k ลดเหลือ 38k pps)
- **ข้อควรระวัง:** จุดที่ loss สูง ns/packet รวมเวลาที่เสียกับ packet ที่ถูกทิ้ง ควรติดป้าย "overload" หรือตัดออกจากกราฟ ns

### 5.2 ข้อ 3.2 — เปิด fragment handling แล้ว packet ปกติใช้ CPU มากขึ้นไหม  `data/3.2_fragment_off_on_plain_udp.csv`
- **วัดอะไร:** CPU ของ B รวมทุก core (`cpu_cores`, perf stat) เมื่อ traffic เป็น UDP 64 B ปกติ (ไม่มี fragment)
- **ตั้งค่า:** xdp, fragment = off / on × 100k ถึง 1M pps ขั้นละ 100k, 60 s, 10 rep, B ใช้ทุก core ตามปกติ
- **กราฟที่ควรทำ:** แกน x = `pps`, แกน y = `cpu_cores` (หรือ `cpu_ns_per_pkt`), 2 เส้น off / on
- **ผลหลัก:** 2 เส้นซ้อนกัน (ต่างไม่เกิน ±0.02 core) **การเปิด fragment handling ไม่มีต้นทุนกับ packet ปกติ**

### 5.3 ข้อ 3.3 — ส่ง fragment อย่างเดียว ปิด/เปิด fragment handling  `data/3.3_fragment_only_off_on.csv`
- **วัดอะไร:**
  1. % datagram ที่ backend ประกอบได้ (`frag_delivery_pct`)
  2. CPU ของ B (`cpu_cores`, `cpu_ns_per_datagram`)
- **ตั้งค่า:** มีแต่ fragment ไม่มี UDP ปกติปน, datagram ละ 2 ชิ้น (frame 90 B), 20k ถึง 200k datagram/s ขั้นละ 20k (= 40k ถึง 400k packet/s), tcpreplay, 60 s, 10 rep
- **กราฟที่ควรทำ**
  1. **แท่ง `frag_delivery_pct` ต่อระดับ** แยก off / on (off = 0%, on ≈ 100%)
  2. **เส้น `cpu_cores` เทียบ datagram/s** 2 เส้น off / on
  3. (เสริม) `cpu_ns_per_datagram` เทียบ datagram/s
- **ผลหลัก:**
  - ปิด: datagram ไปไม่ถึง backend เลย เพราะ XDP ส่ง fragment ขึ้น kernel ของ B ซึ่งเป็นเจ้าของ VIP และไม่มีกฎ LB
  - ปิดใช้ CPU มากกว่าเปิดประมาณ 2.6 เท่า (200k datagram/s: 0.49 กับ 0.19 core, 2,498 กับ 978 ns ต่อ datagram)
- **ข้อควรระวัง:**
  - ตอนเปิดได้ 99.5% ถึง 100% ส่วนที่หายเกิดที่การ์ดคิวเดียวของ C (`c_rx_drops`) ไม่ใช่ที่ B (`loss_lb` ≈ 0, frag_miss = 0)
  - fragment ทุกชิ้นไปตกที่ core เดียวของ B (`cpu_hot_pct` ≈ `cpu_cores` × 100) เพราะชิ้นหลังไม่มี port การ์ดจึงเลือกคิวจาก IP อย่างเดียว

### 5.4 ข้อ 3.5 — จำนวน fragment ต่อ datagram  `data/3.5_fragments_per_datagram.csv`
- **วัดอะไร:** เวลา CPU ของ B ต่อ packet (`cpu_ns_per_pkt`) และต่อ datagram (`cpu_ns_per_datagram`) เมื่อ datagram ถูกแบ่ง N ชิ้น
- **ตั้งค่า:** fragment handling เปิด, N = 1 ถึง 10 (1 = ไม่แบ่ง), ยิง 100k packet/s เท่ากันทุก N (datagram/s = 100k ÷ N), ทุกชิ้น frame 90 B, flow เดิม 1,000 flow, 60 s, 10 rep
- **ทำไมไม่แยก "มี/ไม่มีใน map":** datagram หนึ่งอันมีชิ้นแรก 1 ชิ้น (หา backend แล้วบันทึกลง frag cache) และชิ้นหลัง N−1 ชิ้น (ค้นจาก frag cache) อยู่แล้วตามธรรมชาติ
- **กราฟที่ควรทำ**
  1. **ns ต่อ packet เทียบ N:** เกือบแบน, สูงสุดที่ N = 2 แล้วค่อยลดเข้าหาประมาณ 620 ns
  2. **ns ต่อ datagram เทียบ N:** เกือบเป็นเส้นตรง ประมาณ 600 ns × N
- **ข้อควรระวัง:** ค่าที่ N = 2 และ 9 มี CV สูงจาก 1 ถึง 2 rep ที่ผิดปกติ ควรใช้ median หรือ box plot จาก `results/3.5/runs.csv`

### 5.5 ข้อ 0.3, 4.0, 4.1–4.5 — อัลกอริทึมเลือก backend  `data/4.*`
- **ทำไมเปลี่ยน:** อาจารย์ชี้ว่า quota แบบ 30/30/30 หรือ 60/20/10 อ่านยาก จึงเปลี่ยนเป็น**อัตราส่วนความสามารถ** โดย 1 ส่วน = CPU quota 40% ของ backend
  | ข้อ | scenario | quota | ความหมาย |
  |---|---|---|---|
  | 4.1 | 1 : 1 : 1 | 40/40/40 | backend เท่ากัน |
  | 4.2 | 1 : 1 : 0.5 | 40/40/20 | ช้า 1 ตัว |
  | 4.3 | 1 : 0.5 : 0.5 | 40/20/20 | เร็ว 1 ตัว |
  | 4.5 | 1 : 0.5 : 0.25 | 40/20/10 | ไล่ระดับ |
  | 4.4 | 1 : 1 : 1 → 1 : 1 : 0.5 | 40/40/40 → 40/40/20 ที่ 1/3 ของรอบ | ช้าลงกลางรอบ |
- **0.3 (C0):** ยิงตรงไป backend ไม่ผ่าน LB แบบ sat ได้ 71.4k / 59.2k / 48.0k / 42.4k req/s (ไม่มีตัวไหนติดสาย) ต่อ backend ได้ 24k / 12k / 6.1k req/s ตรงกับอัตราส่วน 1 : 0.5 : 0.25 จริง
- **4.0 baseline (ไม่ผ่าน LB) ที่ load เดียวกับ 4.x:**
  - `fit`: แบ่งงานตามความสามารถพอดี = กรณีดีที่สุด
  - `equal`: แบ่งเท่ากัน = ไม่สนความสามารถ ตัวช้าล้น
  - `single`: backend ตัวเดียวที่ quota 40/20/10% ใช้ยืนยันอัตราส่วน
- **4.1–4.5:** 9 อัลกอริทึม (xdp ecmp / wcmp / awfd4, ipvs rr / wlc, nft rr, ipt rr, nginx least_conn, haproxy leastconn), web-1k (HTTP 1 KB) wrk2 128 connection, load 50 / 75 / 90% ของ C0 + sat 1 rep, 40 s (4.4 = 60 s), 10 rep
- **กราฟที่ควรทำ**
  1. **p99 เทียบ load (ต่อ scenario หนึ่งกราฟ):** แกน x = `level` (%), แกน y = `p99_ms` (log scale), 1 เส้นต่ออัลกอริทึม และเส้นประของ baseline `fit` และ `equal` จาก `4.0_baseline_no_lb.csv` (scenario เดียวกัน)
  2. **สัดส่วนงานต่อ backend:** แท่งซ้อน `b1/b2/b3_req_pct` ที่ load 75% ต่ออัลกอริทึม และเส้นเป้าหมาย 1 : 1 : 0.5 = 40/40/20%, 1 : 0.5 : 0.5 = 50/25/25%, 1 : 0.5 : 0.25 = 57/29/14%
  3. **Ω (throughput ตอน sat ÷ C0):** แท่งต่ออัลกอริทึม × scenario (`omega` ในแถว `level = sat`)
  4. **4.4:** `convergence_s` (เวลาที่กลับมาสมดุลหลัง quota เปลี่ยน) แท่งต่ออัลกอริทึม
- **ผลหลัก (p99 ที่ load 75%):**
  - ดีที่สุดคือ ipvs wlc และ haproxy (3 ถึง 7 ms) ตามด้วย nginx และ xdp wcmp
  - ecmp / rr ล้นทุก scenario ที่ backend ไม่เท่ากัน (p99 เป็นวินาที)
  - awfd4 แย่ทุก scenario (herding: Ω 0.63 ถึง 0.73 แม้ backend เท่ากัน)
  - Ω ของอัลกอริทึมที่แบ่งเท่ากันลดลงตามทฤษฎีคือประมาณ 3 × ส่วนของตัวที่ช้าที่สุด
- **ข้อควรระวัง (สำคัญ):**
  - load ตั้งเป็น % ของ C0 ที่วัดแบบไม่ผ่าน LB แต่ทางผ่าน LB รับได้แค่ประมาณ 0.89 ถึง 0.92 ของ C0 (Ω ตอน sat แม้ 1 : 1 : 1)
  - **ระดับ 90% จึงล้นเกือบทุก LB** p99 ที่ 90% สะท้อนความจุของเส้นทาง ไม่ใช่การแบ่งงาน **ให้ใช้ 50% และ 75% เทียบอัลกอริทึม**
  - **run2 (load 50 / 60 / 70 / 80% ของ C0 ต่ำกว่าเพดาน Ω): รอการทดลอง** ชุดนี้ยังไม่มีข้อมูลของ run2 ให้ทำกราฟและตารางของข้อ 4 จาก run1 เท่านั้น และระบุในกราฟหรือตารางว่า "load 50/60/70/80%: รอการทดลอง"
  - `b3_util` ของ 4.4 เกิน 1 ได้ เพราะหารด้วย quota หลังเปลี่ยน

---

## 6. การทดลองเดิม [เดิม] (ใช้ `results/<โฟลเดอร์>/report.txt` และ `data/summary_all.csv` กรอง `run`)
| ข้อ | วัดอะไร | กราฟที่ควรทำ |
|---|---|---|
| 0.1 [เดิม] | C0 ของ workload ต่างๆ (ยิงตรง backend) | แท่ง C0 ต่อ workload ติดป้าย link-bound |
| 1.1 [เดิม] `1.1-60s` | UDP: CPU ของ B (ทุก core, mpstat) ต่อ packet และ loss ที่ pps ต่างๆ | ns_per_fwd_pkt และ loss_lb เทียบ pps (เส้นต่อ mode) — **mpstat นับ softirq ไม่ครบ ควรใช้ 1.5 หรือ 1.6 แทนเรื่อง CPU** |
| 1.2 [เดิม] `1.2-60s` | HTTP 1 KB: CPU ต่อ request, throughput ตอน sat | แท่ง cpu_us_per_req (keep-alive / close) ต่อ mode |
| 1.3 [เดิม] `1.3-60s` | TCP stream: core ต่อ Gbit/s | แท่ง cores_per_gbit ต่อ mode |
| 1.4 [เดิม] `1.4-60s` | latency ที่ LB เพิ่ม (open-loop 1,000 req/s) | แท่ง Δp50 / Δp99 ต่อ mode (เทียบ direct) |
| 1.5 [เดิม] | CPU ของ B ต่อ packet ด้วย perf cycles (ทุก core) | perf_ns_per_fwd_pkt เทียบ pps ต่อ mode — ค่า % คลาดได้ประมาณ 10% เพราะหารด้วยความถี่ที่อ่านครั้งเดียว (ข้อ 1.6 แก้แล้ว) |
| 2.1–2.3 [เดิม] | เวลาเลือก rule ต่อ packet เมื่อจำนวน VIP = 1, 10, 100, 1000 | lookup_ns เทียบจำนวน VIP (แกน x log) เส้นต่อ mode แยก spread / last |
| 3.0–3.1 [เดิม] | ต้นทุนต่อ packet ทีละขั้นของ xdp_lb (bpf_stats) | แท่งซ้อน xdp_ns: ไม่มี LB, xdp-hash, xdp (+conn_map), xdp + daemon |
| 3.4 [เดิม] | PMTU: DF 1490 B ได้ ICMP frag-needed, 1470 B ถึง backend | แท่ง z_pct ต่อขนาด |

## 7. ข้อจำกัดที่ต้องระบุใต้กราฟหรือในรายงาน
1. **การ์ดของ C (e1000e) มีคิวรับคิวเดียว** ทำงานบน CPU 0 ของ C core เดียว ทิ้ง packet เมื่อเกินประมาณ 500k packet/s ที่ packet เล็ก ตัวเลขฝั่ง backend (loss_e2e, frag_delivery) ที่อัตราสูงจึงเป็นเพดานของ C (เช่น 1.1 ที่ 1M: loss_e2e ประมาณ 49% ขณะที่ loss_lb ≈ 0)
2. **tcpreplay บน A ยิงได้ประมาณ 700k packet/s:** ข้อ 3.3 และ 3.5 จึงไม่เกิน 400k packet/s
3. **xdp ที่ 700k ถึง 1M pps บางรอบ B ทำ neighbor ของ C หาย (fib_failed):** รอบนั้นถูกตัดหรือรันซ้ำ (ดู `replaced/`) ชุดใหม่ตั้ง neighbor เป็น permanent ระหว่างรัน
4. **ข้อ 1.x เดิมใช้ mpstat** ซึ่งนับ softirq ไม่ครบบน kernel ของ B (ไม่มี CONFIG_IRQ_TIME_ACCOUNTING) ชุดใหม่ใช้ perf stat (ref-cycles)
5. **IRQ ของ B:** หลังถอด/ใส่ XDP การ์ด reset และ kernel กระจาย IRQ ไปทุก core เอง ข้อ 3.x ใหม่และข้อ 4 รันในสภาพนี้ (ข้อ 1.6 ผูก core 0 เอง)
6. **ข้อ 4 Ω เพดานประมาณ 0.9:** ดูหัวข้อ 5.5
7. **ระหว่างชุดใหม่มีผู้ใช้อื่นเปลี่ยนการ์ดของ B เป็น 1 คิว** (30 ต.ค.) ตรวจพบก่อนรันและคืนเป็น 8 คิวแล้ว ผลทุกชุดรันที่ 8 คิว

## 8. คอลัมน์ที่ใช้บ่อย
| คอลัมน์ | ความหมาย | หน่วย |
|---|---|---|
| `pps`, `dps`, `rate`, `level` | ระดับที่สั่ง: packet/s, datagram/s, req/s, % ของ C0 | |
| `sent_pps` | ที่ A ยิงได้จริง | packet/s |
| `loss_lb` | packet ที่ B รับแต่ไม่ส่งต่อ ÷ ที่มาถึง B | % |
| `b_cpu0_busy_pct` | (1.6) % เวลาทำงานของ core 0 ของ B | % |
| `cpu_cores` | (3.x) core ที่ B ใช้รวมทุก CPU | core |
| `cpu_hot_pct` | (3.x) % ของ CPU ที่ทำงานหนักที่สุด | % |
| `cpu_ns_per_pkt`, `cpu_ns_per_datagram` | เวลา CPU ของ B ต่อ packet / datagram | ns |
| `frag_delivery_pct` | datagram ที่ backend ประกอบได้ ÷ ที่ส่ง | % |
| `req_s`, `thr` | request/s ที่ได้ (thr = ตอน sat) | req/s |
| `p50_ms` `p99_ms` `p999_ms` | latency (wrk2, รวมทุกชุด) | ms |
| `b1_req_pct` … | สัดส่วน request ที่ backend แต่ละตัวตอบ | % |
| `omega` | throughput ตอน sat ÷ C0 ของ scenario | – |
| `convergence_s` | (4.4) เวลาจาก quota เปลี่ยนจนสมดุล (balance ≤ 1.1 ติดกัน 3 s) | s |
| `*_ci95` | ครึ่งความกว้าง CI95 (t, n−1) ใช้เป็น error bar | |
| `n` | จำนวน rep ที่ใช้ (รอบที่ถูกตัดไม่นับ) | |
