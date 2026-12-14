"""Asks xdp_lb_agent for U and C every 0.5 s, the same way xdp_lb_awfd does.
usage: probe.py COUNT AGENT_IP..."""
import socket, struct, sys, time

count, agents = int(sys.argv[1]), sys.argv[2:]
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.settimeout(1)
for sequence in range(count):
    for ip in agents:
        sock.sendto(struct.pack("!I", sequence), (ip, 9900))
    for _ in agents:
        reply, (ip, _) = sock.recvfrom(12)
        _, utilization, capacity = struct.unpack("!III", reply)
        print(f"{ip} U={utilization / 10:.1f}% C={capacity / 1000:.2f}")
    time.sleep(0.5)
