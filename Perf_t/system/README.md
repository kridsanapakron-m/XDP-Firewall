# ชุดทดสอบ system: load balancer เร็วแค่ไหนและใช้ CPU เท่าไร

ใช้ backend ของชุด `../cgroup` ต้องรัน `../attach_b.sh` และ setup ของชุดนั้นก่อน หรือรันบน A ทีเดียว:
```
../run_all.sh cgroup s1 s2 s3
```

**S1 ความสามารถสูงสุด** (`./s1.sh`, 3.5 ชั่วโมง) UDP 64 ไบต์ หา pps สูงสุดที่ packet หายใน B ไม่เกิน 0.1%
บน 1, 2 และ 4 core เพิ่ม load ทีละเท่าตัวจนเริ่มหาย แล้วค้นหาจนช่วงแคบกว่า 5% และค่าที่ได้ต้องผ่าน 60 วินาที 3 รอบติดกัน
- วัดที่ CPU 2 ความเร็ว: 3.6 GHz คือค่าใช้งานจริง ส่วน 800 MHz ใช้เทียบกันเท่านั้น เพราะที่ 3.6 GHz xdp เร็วกว่า link 1 Gbps
- `lost_before_B` หายก่อนถึง B ไม่ใช่ความผิดของ load balancer ส่วน `dropped_by_card` คือ CPU ของ B รับไม่ทัน
- ถ้า `max_kpps` เท่ากับ 1100 แปลว่า A หรือ link ตันก่อน ให้เขียนว่า "อย่างน้อย"

**S2 งานเว็บ** (`./s2.sh`, 1 ชั่วโมง) load balancer 6 แบบเทียบกับยิงตรง
- `added p50/p99` เวลาที่เพิ่มขึ้นเมื่อขอทีละ request
- `CPU/request` ที่ 30,000 req/s และ `CPU/conn` เมื่อเปิด connection ใหม่ทุก request ที่ 5,000 ครั้ง/s
- `most conn/s` connection ใหม่ต่อวินาทีเมื่อยิงเต็มที่ (ตัวที่ตันอาจเป็น backend ให้ดู `cores then` ของ B คู่กัน)
- `cores/Gbit` CPU ต่อ Gbit เมื่อส่งไฟล์ใหญ่ 16 stream

**S3 เวลาต่อ packet** (`./s3.sh`, 30 นาที) จับเวลาโค้ดบน B โดยตรง
- `N-vips` เมื่อมี 1, 10, 100 และ 1000 VIP ให้ดูว่าโตขึ้นเท่าไร ไม่ใช่เทียบข้ามแบบ เพราะ xdp นับทั้งโปรแกรม แต่ nft และ ipt นับแค่ช่วงหา rule
- `hash/awfd-known/new` flow เดิมและ flow ใหม่, `fragments-off/on` packet ที่ถูกแบ่ง, `too-big` ตอบกลับด้วย ICMP
- `not-ours` ต้นทุนที่ load balancer แบบอื่นจ่ายเพราะ xdp_lb ติดอยู่ตลอด

CPU วัดด้วยตัวนับ `mperf/tsc` ของ CPU เพราะ `mpstat` นับงานรับส่ง packet ไม่ครบ
จบแล้ว B กลับไปใช้ทุก core ที่ความเร็วปกติ ถ้าหยุดกลางทางให้รัน `./b.sh normal` บน B

ผลดิบอยู่ใน `../results/system/<วันที่>` ส่วน `python3 report.py <โฟลเดอร์นั้น>` พิมพ์ตารางและวาด `s1.png`
