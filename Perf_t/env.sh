# The lab, used by every test.
# A = client
A_IP=192.168.100.10
A_IFACE=eno1
# B = load balancer
B=root@192.168.100.20
B_IP=192.168.100.20
B_IFACE=enp1s0f0
# C = backend server
C=root@192.168.100.30
C_IP=192.168.100.30
C_IFACE=eno1

VIP=192.168.100.100
PORT=${PORT:-8080}
REPO=/root/XDP-Firewall

# Results go to results/<suite>/$DAY; set DAY to add to an earlier day
DAY=${DAY:-$(date +%F)}

# give up on a machine that stops answering, instead of waiting forever
ssh() {
    command ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=10 "$@"
}
