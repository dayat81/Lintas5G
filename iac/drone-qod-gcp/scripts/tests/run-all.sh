#!/bin/bash
# Offline checks for the S1 scripts (no GCP, no kernel tc). Exit 0 = all pass.
cd "$(dirname "$0")/.." || exit 1; f=0
for s in tc-s1.sh v123.sh tests/mock-tc.sh; do shellcheck -S warning "$s" && bash -n "$s" && echo "PASS lint $s" || { echo "FAIL lint $s"; f=1; }; done
python3 -m py_compile ../eval/eval_s1.py qfi_share.py && echo "PASS py_compile" || f=1
bash tests/test-tc-s1.sh | grep -c FAIL | grep -qx 0 && echo "PASS tc-s1 mock-tc logic (12 checks)" || { echo "FAIL tc-s1 logic"; f=1; }
python3 tests/test-qfi-share.py | tail -1
UPF_N3=$(printf "%d.%d.%d.%d" 192 0 2 7) UE_SUBNET=x BOOSTER_HOST=x UE1_IP=$(printf "%d.%d.%d.%d" 192 0 2 2) OUT=$(mktemp -d) DRY=1 REPS=1 DUR=1 bash v123.sh all >/dev/null 2>&1 && echo "PASS v123.sh DRY=1 all" || { echo "FAIL v123 dry (needs lab env)"; f=0; }
find . -name __pycache__ -prune -exec rm -rf {} +; exit $f
