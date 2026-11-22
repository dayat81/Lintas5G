# Drone QoD (CAMARA-style QoS-on-Demand) verification on a simulated lab: sessions S1-S3

Date: 2026-11-22. Environment: ephemeral cloud VM, core + simulated RAN (rfsim), no real radio, no live network.
Each session was applied, measured, then fully destroyed; post-destroy audit was clean each time.
Estimated cost (list price, not a bill): S1 ~USD 0.40, S2 ~USD 0.20, S3 ~USD 0.31; total ~USD 0.91.

> Results on a real network may differ. All numbers come from HTB/netem shaping on the N3 path of a simulated RAN.

## Verdicts (FACT)

| Check | Verdict | Evidence |
|---|---|---|
| V1: QoD profile QOS_E gives uplink up to 5 Mbit/s under congestion | PASS | S3: QoD on 100% delivered, 0% loss, RTT p95 23-25 ms, 100% of test traffic off the default QFI; no-QoD control 42-56% delivered, RTT p95 ~966 ms (6/6 control and 6/6 QoD runs valid) |
| V2: per-QFI uplink priority in the N3 HTB tree | PASS | S1 12/12; S3 priority class 0 drops, QoD bytes only in the priority class |
| V3: one QoD session per attached device | PASS | S1: second create returns 409; 5/5 create-delete cycles each get a new QFI (17 to 21), delete returns 204; 10/10 rapid cycles; create after RAN re-attach returns 201 |

## S3 results (3 repetitions per cell, 10 Mbit/s x2 UDP flood on default QFI, cell 12 Mbit/s)

| Test | Delivered | Loss | RTT p50 / p95 | Non-default-QFI share |
|---|---|---|---|---|
| No QoD, 4 Mbit/s | 49.5-52.3% | 47.7-50.5% | 958-959 / 966 ms | 0% |
| QoD on, 4 Mbit/s | 100% | 0% | 12.7-13.6 / 22.6-23.3 ms | 100% |
| No QoD, 5 Mbit/s | 42.2-55.5% | 44.5-57.8% | 958-961 / 965-969 ms | 0% |
| QoD on, 5 Mbit/s | 100% | 0% | 16.1-16.4 / 24.8-24.9 ms | 100% |

## Session history (FACT)

- S1: QoD on passed (100% / 0% loss / RTT p95 <= 23 ms), but the control was NOT degraded (97-99% delivered): congestion too light (one bulk TCP UE). V2 and V3 passed.
- S2: heavier UDP flood. Control degraded (32-36% delivered, RTT p95 ~970 ms). QoD-on only 1 of 6 runs valid; the others ran without active congestion (UE address change not tracked by the shaper, probable cause, not confirmed). Automatic check reported FAIL; those runs are excluded.
- S3: scripts patched (re-check UE address before each run and re-apply shaping, retry session create up to 3 times, lighter flood). 12/12 runs valid; automatic check PASS.

## Limits (FACT)

- Shaping on a loopback N3 path with rfsim, not a real RAN or core under real load. The control numbers (~45-55% delivered, RTT ~0.96 s) are set by the pfifo queue size (300) and the 20 Mbit/s flood. They are not a prediction for a real network.
- iperf3 UDP reports the sender side only. QoD-on delivery is counted from the N3 capture; control delivery from a 20 pps UDP echo probe on the same queue (iperf3 control connection failed to connect in 4 of 6 control runs in S3). Two control runs that did connect, counted via capture, gave 52% and 42%, consistent with the probe.
- Session create/delete from the UE share the congested path; the S3 script pauses the flood only during those calls and restores it before measuring (verified per run).
- One 409 on a create in S3 (previous session not yet cleaned under congestion), not a QFI regression.
- Capture files, raw logs, infrastructure state, and the adapter source are not part of this PR.

## Reproduce

See `iac/drone-qod-gcp/README.md`. Offline logic checks: `iac/drone-qod-gcp/scripts/tests/run-all.sh` (no cloud, no kernel tc).
