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
PORT=8080
REPO=/root/XDP-Firewall
