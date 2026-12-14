#!/bin/bash
# B: put one load balancer in front of the three backends of C, removing the one before.
# usage: lb.sh VARIANT [W1 W2 W3]     the weights only count for ipvs-wlc, nginx-lc and haproxy-lc
#   xdp-hash     xdp_lb, backend from a hash of the connection        replies go C -> A (DSR)
#   xdp-awfd     xdp_lb, backend from the CPU the agents report       DSR
#   ipvs-rr      IPVS, backends in turn                               DSR
#   ipvs-wlc     IPVS, fewest connections per weight                  DSR
#   nft-rr       nftables DNAT, backends in turn                      replies go C -> B -> A
#   ipt-rr       iptables DNAT, backends in turn                      replies go C -> B -> A
#   nginx-lc     nginx stream proxy, fewest connections per weight    B opens its own connection
#   haproxy-lc   haproxy TCP proxy, fewest connections per weight     B opens its own connection
set -eu
HERE=$(realpath "$(dirname "$0")")
source $HERE/../env.sh
W=(${2:-1} ${3:-1} ${4:-1})
cd $REPO

# Remove the load balancer before (the names are those of the old suite, so it goes too).
pkill -x xdp_lb_awfd || true
ipvsadm -C 2>/dev/null || true
modprobe -r ip_vs_rr ip_vs_wlc ip_vs 2>/dev/null || true     # also empties the IPVS connection table
nft delete table ip perf_lb 2>/dev/null || true
iptables-legacy -t nat -D PREROUTING -j PERF_LB 2>/dev/null || true
iptables-legacy -t nat -F PERF_LB 2>/dev/null || true
iptables-legacy -t nat -X PERF_LB 2>/dev/null || true
for pid in /run/perf-lb-nginx.pid /run/perf-lb-haproxy.pid; do
    [ -f $pid ] && kill $(cat $pid) && rm -f $pid && sleep 1 || true
done

case $1 in
    xdp-hash) ./xdp_lb_userspace load $HERE/cgroup.sql ;;
    xdp-awfd) ./xdp_lb_userspace load $HERE/cgroup.sql conf/awfd.sql ;;
    *)        ./xdp_lb_userspace load $HERE/no-vip.sql ;;
esac
./xdp_lb_userspace apply > /dev/null

case $1 in
xdp-hash) ;;
xdp-awfd)
    setsid ./xdp_lb_awfd -v > /var/log/xdp_lb_awfd.log 2>&1 < /dev/null & ;;
ipvs-rr | ipvs-wlc)
    ipvsadm -A -t $VIP:$PORT -s ${1#ipvs-}
    for i in 1 2 3; do ipvsadm -a -t $VIP:$PORT -r 192.168.20$i.2 -i -w ${W[i-1]}; done ;;
nft-rr)
    nft -f - <<NFT
table ip perf_lb {
    chain prerouting {
        type nat hook prerouting priority dstnat;
        ip daddr $VIP tcp dport $PORT dnat to numgen inc mod 3 map { 0 : 192.168.201.2, 1 : 192.168.202.2, 2 : 192.168.203.2 }
    }
}
NFT
    ;;
ipt-rr)
    iptables-legacy -t nat -N PERF_LB
    iptables-legacy -t nat -A PERF_LB -d $VIP -p tcp --dport $PORT -m statistic --mode nth --every 3 --packet 0 -j DNAT --to-destination 192.168.201.2
    iptables-legacy -t nat -A PERF_LB -d $VIP -p tcp --dport $PORT -m statistic --mode nth --every 2 --packet 0 -j DNAT --to-destination 192.168.202.2
    iptables-legacy -t nat -A PERF_LB -d $VIP -p tcp --dport $PORT -j DNAT --to-destination 192.168.203.2
    iptables-legacy -t nat -A PREROUTING -j PERF_LB ;;
nginx-lc)
    module=/usr/lib/nginx/modules/ngx_stream_module.so
    {
        [ -f $module ] && echo "load_module $module;"
        cat <<NGINX
worker_processes auto;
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
    server { listen $VIP:$PORT reuseport; proxy_pass backends; }
}
NGINX
    } > /etc/nginx/perf-lb.conf
    nginx -c /etc/nginx/perf-lb.conf < /dev/null ;;
haproxy-lc)
    mkdir -p /etc/haproxy
    cat > /etc/haproxy/perf-lb.cfg <<HAPROXY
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
HAPROXY
    haproxy -f /etc/haproxy/perf-lb.cfg < /dev/null > /dev/null 2>&1 ;;
*)
    echo "unknown variant: $1" >&2; exit 1 ;;
esac
