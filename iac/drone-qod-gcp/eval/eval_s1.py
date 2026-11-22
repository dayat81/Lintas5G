#!/usr/bin/env python3
"""eval_s1.py <outdir> : V1/V2 pass criteria from v123.sh artefacts. Writes <outdir>/V1V2-verdict.json, prints a table.
Files: v1-<mbit>-<on|off>-<rep>.json (iperf3 -u -J, client), .ping (ping -D output), .qfi.json (qfi_share.py), tc-v1-*-{pre,post}.txt (tc -s class)."""
import glob, json, os, re, statistics, sys
d = sys.argv[1]; rows = []; ok_all = True
def ping_p95(p):
    v = [float(x) for x in re.findall(r"time=([\d.]+) ms", open(p).read())] if os.path.exists(p) else []
    return (sorted(v)[max(0, int(len(v) * 0.95) - 1)] if v else None)
def cls(path):  # {classid: (bytes, dropped)}
    o = {}; c = None
    for l in open(path):
        m = re.match(r"class htb (1:\d+)", l)
        if m: c = m.group(1)
        m = re.search(r"Sent (\d+) bytes \d+ pkt \(dropped (\d+)", l)
        if m and c: o[c] = (int(m.group(1)), int(m.group(2))); c = None
    return o
for f in sorted(glob.glob(os.path.join(d, "v1-*-*-*.json"))):
    b = os.path.basename(f)[:-5]
    if b.endswith(".qfi"): continue
    m = re.match(r"v1-(\d+)-(on|off)-(\d+)", b)
    if not m: continue
    mb, mode, rep = int(m[1]), m[2], int(m[3])
    j = json.load(open(f))["end"]["sum"]
    off = mb * 1e6; gp = j["bytes"] * 8 / j["seconds"] if j.get("seconds") else 0
    q = json.load(open(f[:-5] + ".qfi.json")) if os.path.exists(f[:-5] + ".qfi.json") else {}
    # iperf3 UDP client JSON is sender-side only: delivered packets are taken from the N3 capture (lo, dequeued after HTB/netem).
    sent = j.get("packets") or 0
    if q.get("total") is not None and sent:
        dp = min(100.0, 100 * q["total"] / sent); gp = off * dp / 100; j = dict(j, lost_percent=100 - dp)
    rows.append(dict(run=b, mbit=mb, mode=mode, rep=rep, goodput_pct=round(100 * gp / off, 1), loss_pct=round(j.get("lost_percent", 0), 2),
                     jitter_ms=round(j.get("jitter_ms", 0), 2), rtt_p95_ms=ping_p95(f[:-5] + ".ping"), share_not_qfi1=q.get("share_not_qfi1")))
def agg(mb, mode, k):
    v = [r[k] for r in rows if r["mbit"] == mb and r["mode"] == mode and r[k] is not None]
    return min(v) if k in ("goodput_pct", "share_not_qfi1") and v else (max(v) if v else None)
v1 = {}
for mb in (4, 5):
    c = dict(goodput_ge95=(agg(mb, "on", "goodput_pct") or 0) >= 95, loss_le1=(agg(mb, "on", "loss_pct") if agg(mb, "on", "loss_pct") is not None else 99) <= 1,
             qfi_share_ge99=(agg(mb, "on", "share_not_qfi1") or 0) >= 0.99, rtt_p95_lt140=(agg(mb, "on", "rtt_p95_ms") or 1e9) < 140, jitter_lt60=(agg(mb, "on", "jitter_ms") if agg(mb, "on", "jitter_ms") is not None else 99) < 60)
    v1[f"{mb}M"] = dict(checks=c, PASS=all(c.values()))
ctl = [r["goodput_pct"] * r["mbit"] / 100 for r in rows if r["mode"] == "off" and r["mbit"] >= 4]
v1["control_off_lt3Mbit"] = dict(max_goodput_mbit=round(max(ctl), 2) if ctl else None, PASS=bool(ctl) and max(ctl) < 3)
v1["6M_info_only"] = [r for r in rows if r["mbit"] == 6]
v2 = {}
for pre in sorted(glob.glob(os.path.join(d, "tc-v1-*-on-*-pre.txt"))):
    post = pre.replace("-pre.txt", "-post.txt")
    if not os.path.exists(post): continue
    a, z = cls(pre), cls(post); g = lambda c, i: z.get(c, (0, 0))[i] - a.get(c, (0, 0))[i]
    v2[os.path.basename(pre)[:-8]] = dict(prio0_bytes=g("1:31", 0), prio0_drops=g("1:31", 1), bulk_drops=g("1:32", 1), other_drops=g("1:40", 1),
                                         PASS=g("1:31", 1) <= 0.001 * max(1, g("1:31", 0) // 1200) and (g("1:32", 1) + g("1:40", 1)) > 0)
res = dict(V1=v1, V2=v2, rows=rows)
res["V1_PASS"] = v1["4M"]["PASS"] and v1["5M"]["PASS"] and v1["control_off_lt3Mbit"]["PASS"]
res["V2_PASS"] = bool(v2) and all(x["PASS"] for x in v2.values())
json.dump(res, open(os.path.join(d, "V1V2-verdict.json"), "w"), indent=1)
for r in rows: print(r)
print("V1_PASS", res["V1_PASS"], "V2_PASS", res["V2_PASS"]); sys.exit(0 if res["V1_PASS"] and res["V2_PASS"] else 1)
