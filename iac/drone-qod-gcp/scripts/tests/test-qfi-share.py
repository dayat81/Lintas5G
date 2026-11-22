#!/usr/bin/env python3
"""Synthetic pcap (loopback-ethernet) to check qfi_share.py parsing. Offline."""
import os, struct, subprocess, sys, tempfile
def pkt(qfi, port):
    inner = bytes([0x45,0,0,40,0,0,0,0,64,17,0,0,10,45,0,2,10,45,0,1]) + struct.pack(">HHHH", 40000, port, 12, 0) + b"\0\0\0\0"
    gtp = bytes([0x34, 0xff]) + struct.pack(">H", len(inner)+8) + b"\0\0\0\1" + b"\0\0\0\x85" + bytes([1, 0x10, qfi, 0]) 
    gtp = bytes([0x34, 0xff]) + struct.pack(">H", len(inner)+8) + struct.pack(">I", 1) + bytes([0,0,0,0x85]) + bytes([1, 0, qfi, 0])
    udp = struct.pack(">HHHH", 2152, 2152, 8+len(gtp)+len(inner), 0)
    ip = bytes([0x45,0,0,0,0,0,0,0,64,17,0,0,127,0,1,1,127,0,0,7])
    return b"\0"*12 + b"\x08\x00" + ip + udp + gtp + inner
p = tempfile.mktemp()
with open(p, "wb") as f:
    f.write(struct.pack("<IHHiIII", 0xa1b2c3d4, 2, 4, 0, 0, 65535, 1))
    for q, port in [(5,5210)]*9 + [(1,5210)] + [(1,5201)]*4 + [(5,5999)]:
        b = pkt(q, port); f.write(struct.pack("<IIII", 0, 0, len(b), len(b)) + b)
o = subprocess.check_output([sys.executable, os.path.join(os.path.dirname(__file__), "..", "qfi_share.py"), p, "5210"]).decode()
print(o.strip()); os.unlink(p)
import json; d = json.loads(o)
assert d["total"] == 10 and d["by_qfi"] == {"5": 9, "1": 1} and d["share_not_qfi1"] == 0.9, d
print("PASS qfi_share")
