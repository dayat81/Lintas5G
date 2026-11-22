#!/usr/bin/env python3
"""udp_probe.py <dst_ip> <port> <seconds> [pps=20] : UDP RTT probe (run in netns ue1). Prints JSON {sent,recv,rtts_ms}.
Probe packets use the same QoD-matched server port family as the test traffic so they ride the same QFI/queue."""
import json, socket, struct, sys, time
dst, port, dur = sys.argv[1], int(sys.argv[2]), float(sys.argv[3]); pps = float(sys.argv[4]) if len(sys.argv) > 4 else 20
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(0.001)
sent = 0; rtts = {}; t0 = time.time(); nxt = t0
def drain():
    try:
        while True:
            d, _ = s.recvfrom(2048); seq, t = struct.unpack("!Id", d[:12]); rtts.setdefault(seq, (time.time() - t) * 1000)
    except socket.timeout: pass
while time.time() - t0 < dur:
    if time.time() >= nxt:
        s.sendto(struct.pack("!Id", sent, time.time()) + b"\0" * 52, (dst, port)); sent += 1; nxt += 1.0 / pps
    drain()
end = time.time() + 2
while time.time() < end: drain()
print(json.dumps({"sent": sent, "recv": len(rtts), "rtts_ms": [round(v, 2) for v in rtts.values()]}))
