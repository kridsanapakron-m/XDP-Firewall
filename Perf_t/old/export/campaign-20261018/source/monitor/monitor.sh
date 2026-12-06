#!/bin/bash
# ระบบวัด CPU สำหรับข้อ 1: node_exporter (perf cycles + /proc/stat + NIC) บน A B C และ Prometheus + Grafana บน A
# รันเป็น transient unit ของ systemd (ไม่รันตอนบูต)  Grafana/Prometheus ฟังที่ 127.0.0.1 เท่านั้น
# ใช้:  /opt/monitor/monitor.sh start|stop|status
#       ดูจาก Mac: ssh -L 3000:127.0.0.1:3000 xdp@<A> แล้วเปิด http://localhost:3000
M=/opt/monitor
HOSTS="192.168.100.10 192.168.100.20 192.168.100.30"
NEFLAGS="--collector.disable-defaults --collector.cpu --collector.stat --collector.softirqs --collector.netdev
 --collector.meminfo --collector.loadavg --collector.cpufreq --collector.perf --collector.perf.cpus=0-7
 --collector.perf.hardware-profilers=CpuCycles --collector.perf.disable-software-profilers --collector.perf.disable-cache-profilers"
on() { local ip=$1; shift; if [ $ip = 192.168.100.10 ]; then bash -c "$*"; else ssh -n -o BatchMode=yes -o ConnectTimeout=5 root@$ip "$*"; fi; }
unit_up() { systemctl is-active --quiet $1 || systemd-run --quiet --unit=$1 "${@:2}"; }

start() {
    local ip
    for ip in $HOSTS; do
        on $ip "systemctl is-active --quiet monitor-node-exporter || systemd-run --quiet --unit=monitor-node-exporter \
            $M/node_exporter/node_exporter --web.listen-address=$ip:9100 $(echo $NEFLAGS)"
    done
    unit_up monitor-prometheus $M/prometheus/prometheus --config.file=$M/prometheus.yml --web.listen-address=127.0.0.1:9090 \
        --storage.tsdb.path=$M/data/prometheus --storage.tsdb.retention.time=90d
    unit_up monitor-grafana --working-directory=$M/grafana $M/grafana/bin/grafana server --homepath $M/grafana --config $M/grafana.ini
    sleep 5; status
}
stop() {
    local ip
    systemctl stop monitor-grafana monitor-prometheus 2>/dev/null
    for ip in $HOSTS; do on $ip "systemctl stop monitor-node-exporter 2>/dev/null"; done
    status
}
status() {
    local ip
    for ip in $HOSTS; do
        printf 'node_exporter %-15s %s\n' $ip "$(curl -s -m 2 http://$ip:9100/metrics | grep -c '^node_perf_cpucycles_total' | sed 's/^0$/DOWN/;s/^[0-9]*$/& cpu counters/')"
    done
    printf 'prometheus    %s\n' "$(curl -s -m 2 http://127.0.0.1:9090/-/ready || echo DOWN)"
    printf 'grafana       %s\n' "$(curl -s -m 2 http://127.0.0.1:3000/api/health | tr -d '\n ' || echo DOWN)"
}

case ${1:-} in
    start|stop|status) $1 ;;
    *) sed -n '2,5p' "$0"; exit 1 ;;
esac
