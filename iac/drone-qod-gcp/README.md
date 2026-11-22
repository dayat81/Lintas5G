# drone-qod-gcp: QoD verification scripts (S1-S3)

Results: `docs/results/2026-11-22-drone-qod-gcp-verification.md`.

- `scripts/tc-s1.sh`: HTB/netem tree on the N3 path, one priority class and one bulk class per QFI (`up|set|down|status`).
- `scripts/v123.sh` (S1: V1/V2/V3), `scripts/v2.sh` (S2), `scripts/v3.sh` (S3, flood pause around API calls).
- `scripts/qfi_share.py`: counts uplink GTP-U packets per QFI from a capture.
- `scripts/udp_echo.py`, `scripts/udp_probe.py`: 20 pps UDP echo probe for RTT/loss under congestion.
- `eval/eval_s1.py`, `eval_s2.py`, `eval_s3.py`: turn run output into a verdict.
- `evidence/S2-verdict.json`, `S3-verdict.json`: per-run metrics (no capture, no logs).
- `scripts/tests/`: offline tests with a mock `tc`.

Environment is supplied at run time, never committed: `UPF_N3`, `UE_SUBNET`, `BOOSTER_HOST`, `UE1_IP`, `APPKEY_FILE`.
The booster/adapter source and cloud deployment scripts are not included.
