#!/usr/bin/env python3
"""qfi_share.py <lo.pcap> <test_udp_port> : UL GTP-U (dst <UPF-N3-addr>:2152) packets whose INNER udp dport == test port, counted per QFI.
Pure python classic-pcap parser (no scapy). Prints JSON {"total":n,"by_qfi":{...},"share_not_qfi1":x}. Not yet run on a real N3 capture."""
import json, struct, sys
def parse(path, port):
    by = {}
    with open(path, "rb") as f:
        h = f.read(24)
        if len(h) < 24: return by
        mg = struct.unpack("<I", h[:4])[0]
        e = "<" if mg in (0xa1b2c3d4, 0xa1b23c4d) else ">"
        link = struct.unpack(e + "I", h[20:24])[0]
        off = {1: 14, 0: 4, 113: 16, 12: 0, 101: 0}.get(link, 14)
        while True:
            ph = f.read(16)
            if len(ph) < 16: break
            n = struct.unpack(e + "IIII", ph)[2]
            d = f.read(n)[off:]
            if len(d) < 68 or d[0] >> 4 != 4 or d[9] != 17: continue
            ihl = (d[0] & 15) * 4
            if ihl != 20 or d[16:20] != bytes([127, 0, 0, 7]): continue
            if struct.unpack(">H", d[22:24])[0] != 2152: continue
            g = d[28:]
            if not g[0] & 0x04: continue                       # no extension header present -> QFI 1 default not signalled
            qfi = g[8 + 4 + 2] & 0x3f if len(g) > 14 else 0   # ext hdr: @40 len, @41 type, @42 QFI (IP20+UDP8+GTP8+4)
            inner = g[8 + 4 + 4:]
            if len(inner) < 24 or inner[9] != 17: continue
            if struct.unpack(">H", inner[22:24])[0] == port:
                by[qfi] = by.get(qfi, 0) + 1
    return by
if __name__ == "__main__":
    by = parse(sys.argv[1], int(sys.argv[2])); t = sum(by.values())
    print(json.dumps({"total": t, "by_qfi": by, "share_not_qfi1": round(1 - by.get(1, 0) / t, 4) if t else None}))
