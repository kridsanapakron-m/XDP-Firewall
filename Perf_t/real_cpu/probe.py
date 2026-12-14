"""Asks xdp_lb_agent for U and C the way xdp_lb_awfd does, every 0.5 s.
usage: probe.py AGENT_IP COUNT"""
import socket, struct, sys, time

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.settimeout(1)
for sequence in range(int(sys.argv[2])):
    sock.sendto(struct.pack("!I", sequence), (sys.argv[1], 9900))
    _, utilization, capacity = struct.unpack("!III", sock.recv(12))
    print(f"U={utilization / 10:.1f}% C={capacity / 1000:.2f} CPUs")
    time.sleep(0.5)
