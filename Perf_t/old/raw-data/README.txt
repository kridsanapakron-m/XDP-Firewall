ไฟล์ดิบของผลการทดลองที่ใช้ล่าสุด แยกตามข้อ (สร้าง 2026-11-06)
ไม่มีผลของ awfd4 เดิมและ xdp wcmp  ข้อ 3.1 และข้อ 4 ใช้ awfd4s เท่านั้น

โฟลเดอร์   ที่มา
0.1        results/20261018/0.1
0.3        results/20261018/0.3
1.1        results/20261018/1.1-60s
1.2        results/20261018/1.2-60s
1.3        results/20261018/1.3-60s
1.4        results/20261018/1.4-60s
1.5        results/20261018/1.5
1.6        results/20261018/1.6
2.1        results/20261018/2.1
2.2        results/20261018/2.2
2.3        results/20261018/2.3
3.0        results/20261018/3.0
3.1        results/20261106/3.1  (XDP_TX + awfd4s, ตัดแบบ xdp ออก เหลือ 100 รอบ)
3.2        results/20261018/3.2  (B ใช้ 1 core)
3.3        results/20261018/3.3  (B ใช้ 1 core)
3.4        results/20261018/3.4
3.5        results/20261018/3.5
4.0        results/20261018/4.0
4.1-4.5    รวม 3 ชุดในโฟลเดอร์เดียว 330 รอบต่อข้อ
             load 50 60 70 80%  จาก results/20261018/<ข้อ>  (ตัด awfd4 เดิมและ xdp wcmp ออก)
             awfd4s             จาก results/20261018/<ข้อ>-awfd4s  (10 rep + sat 3 rep)
             sat                จาก results/20261018/<ข้อ>-run1  (rep 1 ตัด awfd4 เดิมและ xdp wcmp ออก)

ไฟล์ของแต่ละรอบ: <ชื่อรอบ>-r<rep>.*
  .meta          ค่าตั้งต้น เวลาเริ่ม เวลาจบ
  .client        ผลจากตัวยิง
  .a0 .a1        ตัวนับของ A ก่อนและหลังยิง  (.b0 .b1 = B, .c0 .c1 = C)
  .cpu-a/b/c.json.gz  mpstat ของแต่ละเครื่อง
  .perf.csv      perf stat (ข้อ 1.6 3.2 3.3 3.5)
  .p0 .p1        cycles จาก node_exporter (ข้อ 1.5)
  .lookup        bpftrace (ข้อ 2.2 2.3)
  .ts            ค่าทุกวินาที (ข้อ 4.0 dynamic และ 4.4)
ไฟล์ของแต่ละข้อ: report.txt runs.csv summary.csv c0.tsv env-a/b/c.txt
  ข้อ 4.1-4.5: report.txt runs.csv summary.csv สร้างใหม่จากไฟล์ในโฟลเดอร์นี้
               env-*.awfd4s.txt และ env-*.sat.txt คือสภาพเครื่องของอีก 2 ชุด
ไม่มีไฟล์ pcap ของ fragment เพราะสร้างใหม่ได้จากสคริปต์
