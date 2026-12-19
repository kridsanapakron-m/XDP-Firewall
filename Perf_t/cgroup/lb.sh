#!/bin/bash
# Run on B: put one load balancer in front of the three backends, removing the one before.
# usage: lb.sh xdp-hash|xdp-awfd|ipvs-rr|ipvs-wlc|nft-rr|ipt-rr|nginx-lc|haproxy-lc|none [W1 W2 W3]
# The weights are used only by ipvs-wlc, nginx-lc and haproxy-lc. For the system suite:
# PROTO=udp, PORT=5001, CORES=2 (nginx on cores 0-1) and XDP_SQL=conf/fragment.sql (more xdp_lb config).
set -eu
HERE=$(realpath $(dirname $0))
source $HERE/../env.sh
W=(${2:-1} ${3:-1} ${4:-1})
PROTO=${PROTO:-tcp}
cd $REPO

pkill -x xdp_lb_awfd || true
ipvsadm -C 2>/dev/null || true
modprobe -r ip_vs_rr ip_vs_wlc ip_vs 2>/dev/null || true    # also clears the IPVS connections
nft delete table ip perf_lb 2>/dev/null || true
iptables-legacy -t nat -D PREROUTING -j PERF_LB 2>/dev/null || true
iptables-legacy -t nat -F PERF_LB 2>/dev/null || true
iptables-legacy -t nat -X PERF_LB 2>/dev/null || true
modprobe -r iptable_nat 2>/dev/null || true    # even empty, it costs the next load balancer time
conntrack -F 2>/dev/null || true               # old NAT entries would bypass the next load balancer
for pid in /run/perf-lb-nginx.pid /run/perf-lb-haproxy.pid; do
    [ -f $pid ] && kill $(cat $pid) && rm -f $pid && sleep 1 || true
done

# xdp_lb has the VIP only in the xdp variants; otherwise it passes everything to the kernel
sed "s/'tcp'/'$PROTO'/; s/8080/$PORT/" $HERE/cgroup.sql > /tmp/lb.sql
case $1 in
    xdp-hash) ./xdp_lb_userspace load /tmp/lb.sql ${XDP_SQL:-} ;;
    xdp-awfd) ./xdp_lb_userspace load /tmp/lb.sql conf/awfd.sql ${XDP_SQL:-} ;;
    *)        ./xdp_lb_userspace load $HERE/no-vip.sql ;;
esac
./xdp_lb_userspace apply > /dev/null

case $1 in
xdp-hash | none) ;;
xdp-awfd)
    setsid ./xdp_lb_awfd -v > /var/log/xdp_lb_awfd.log 2>&1 < /dev/null &
    ;;
ipvs-rr | ipvs-wlc)
    service="-${PROTO:0:1} $VIP:$PORT"
    ipvsadm -A $service -s ${1#ipvs-}
    for i in 1 2 3; do
        ipvsadm -a $service -r 192.168.20$i.2 -i -w ${W[i-1]}
    done
    ;;
nft-rr)
    nft -f - <<EOF
table ip perf_lb {
    chain prerouting {
        type nat hook prerouting priority dstnat;
        ip daddr $VIP $PROTO dport $PORT dnat to numgen inc mod 3 map { 0 : 192.168.201.2, 1 : 192.168.202.2, 2 : 192.168.203.2 }
    }
}
EOF
    ;;
ipt-rr)
    rule="-t nat -A PERF_LB -d $VIP -p $PROTO --dport $PORT"
    iptables-legacy -t nat -N PERF_LB
    iptables-legacy $rule -m statistic --mode nth --every 3 --packet 0 -j DNAT --to-destination 192.168.201.2
    iptables-legacy $rule -m statistic --mode nth --every 2 --packet 0 -j DNAT --to-destination 192.168.202.2
    iptables-legacy $rule -j DNAT --to-destination 192.168.203.2
    iptables-legacy -t nat -A PREROUTING -j PERF_LB
    ;;
nginx-lc)
    if [ $PROTO = udp ]; then udp="udp" one_way="proxy_responses 0;"; else udp="" one_way=""; fi
    module=/usr/lib/nginx/modules/ngx_stream_module.so
    [ -f $module ] && echo "load_module $module;" > /etc/nginx/perf-lb.conf || : > /etc/nginx/perf-lb.conf
    cat >> /etc/nginx/perf-lb.conf <<EOF
worker_processes ${CORES:-auto};
worker_rlimit_nofile 65536;
pid /run/perf-lb-nginx.pid;
error_log /var/log/perf-lb-nginx.err;
events { worker_connections 16384; }
stream {
    upstream backends {
        least_conn;
        server 192.168.201.2:$PORT weight=${W[0]};
        server 192.168.202.2:$PORT weight=${W[1]};
        server 192.168.203.2:$PORT weight=${W[2]};
    }
    server { listen $VIP:$PORT $udp reuseport; proxy_pass backends; $one_way }
}
EOF
    ${CORES:+taskset -c 0-$((CORES - 1))} nginx -c /etc/nginx/perf-lb.conf < /dev/null
    ;;
haproxy-lc)
    mkdir -p /etc/haproxy
    cat > /etc/haproxy/perf-lb.cfg <<EOF
global
    daemon
    maxconn 200000
    pidfile /run/perf-lb-haproxy.pid
defaults
    mode tcp
    timeout connect 5s
    timeout client 60s
    timeout server 60s
frontend vip
    bind $VIP:$PORT
    default_backend web
backend web
    balance leastconn
    server b1 192.168.201.2:$PORT weight ${W[0]}
    server b2 192.168.202.2:$PORT weight ${W[1]}
    server b3 192.168.203.2:$PORT weight ${W[2]}
EOF
    haproxy -f /etc/haproxy/perf-lb.cfg < /dev/null > /dev/null 2>&1
    ;;
*)
    echo "unknown load balancer: $1" >&2
    exit 1
    ;;
esac
