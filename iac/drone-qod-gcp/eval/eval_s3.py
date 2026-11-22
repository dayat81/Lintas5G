#!/usr/bin/env python3
"""eval_s3.py <outdir>: control vs QoD ON under heavy congestion. Delivered% from N3 pcap (post-HTB/netem) / iperf sender packets; RTT from UDP echo probe."""
import glob, json, os, re, statistics, sys
d = sys.argv[1]; rows = []
def pct(v, p): v = sorted(v); return round(v[min(len(v) - 1, max(0, int(round(p / 100 * len(v))) - 1))], 1) if v else None
for f in sorted(glob.glob(os.path.join(d, "c-*-*-*.json"))):
    b = os.path.basename(f)[:-5]
    m = re.match(r"c-(\d+)-(on|off)-(\d+)$", b)
    if not m or b.endswith((".qfi",".probe")) or not os.path.exists(f[:-5] + ".qfi.json"): continue
    vf = f[:-5] + ".valid.json"; val = json.load(open(vf)) if os.path.exists(vf) else {"valid": False}
    s = json.load(open(f))["end"].get("sum"); q = json.load(open(f[:-5] + ".qfi.json")); pr = json.load(open(f[:-5] + ".probe.json"))
    if s and s.get("packets"): dp = min(100.0, 100 * q["total"] / s["packets"]); src = "iperf+n3pcap"
    else: dp = 100 * pr["recv"] / max(1, pr["sent"]); src = "probe(iperf control failed under congestion)"   # same port family/queue as test flow
    rt = pr["rtts_ms"]
    rows.append(dict(run=b, src=src, mbit=int(m[1]), mode=m[2], rep=int(m[3]), delivered_pct=round(dp, 1), loss_pct=round(100 - dp, 1), delivered_mbit=round(dp * int(m[1]) / 100, 2),
                     rtt_p50_ms=pct(rt, 50), rtt_p95_ms=pct(rt, 95), probe_loss_pct=round(100 * (1 - pr["recv"] / max(1, pr["sent"])), 1), qfi_not1=q.get("share_not_qfi1") if s else None, iperf_connected=bool(s), valid=val["valid"], flood_alive=val.get("flood_alive"), bulk_MB=round(val.get("bulk_bytes", 0) / 1e6, 1)))
res = dict(rows=rows); ok = True
for mb in (4, 5):
    on = [r for r in rows if r["mbit"] == mb and r["mode"] == "on" and r["valid"]]; off = [r for r in rows if r["mbit"] == mb and r["mode"] == "off" and r["valid"]]
    res[f"valid_runs_{mb}M"] = dict(on=len(on), off=len(off))
    if len(on) < 3 or not off: ok = False; continue
    c_on = dict(delivered_ge95=min(r["delivered_pct"] for r in on) >= 95, loss_le1=max(r["loss_pct"] for r in on) <= 1, qfi_ge99=min(r["qfi_not1"] or 0 for r in on) >= 0.99, rtt_p95_lt140=max(r["rtt_p95_ms"] or 1e9 for r in on) < 140)
    c_off = dict(delivered_lt90=max(r["delivered_pct"] for r in off) < 90, rtt_p95_higher=min(r["rtt_p95_ms"] or 0 for r in off) > max(r["rtt_p95_ms"] or 0 for r in on))
    res[f"{mb}M"] = dict(on=c_on, control=c_off, PASS=all(c_on.values()) and all(c_off.values())); ok &= res[f"{mb}M"]["PASS"]
res["PASS"] = ok; json.dump(res, open(os.path.join(d, "S3-verdict.json"), "w"), indent=1)
for r in rows: print(r)
print("S2_PASS", ok)
