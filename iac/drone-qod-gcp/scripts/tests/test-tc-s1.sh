#!/bin/bash
# Logic test of tc-s1.sh against mock-tc (no kernel). Checks: valid ordering, idempotent re-up, live set, rate<=ceil, down empties state, bad input rejected.
cd "$(dirname "$0")/.." || exit 1
ip4(){ printf "%d.%d.%d.%d" "$@"; }; UPF_N3=$(ip4 192 0 2 7); export UPF_N3; M=$(mktemp -d); mkdir "$M/bin"; cp tests/mock-tc.sh "$M/bin/tc"; export PATH="$M/bin:$PATH" MOCK_STATE="$M/st" UE1_IP=$(ip4 192 0 2 2)
f=0; ok(){ echo "PASS $1"; }; ko(){ echo "FAIL $1"; f=1; }
./tc-s1.sh up >/dev/null && ok "up on empty" || ko "up on empty"
n1=$(sort "$M/st/c" | md5sum); ./tc-s1.sh up >/dev/null && ok "second up (idempotent, no dup error)" || ko "second up"
[ "$n1" = "$(sort "$M/st/c" | md5sum)" ] && ok "class set identical after re-up" || ko "class set differs"
[ "$(wc -l < "$M/st/c")" = 6 ] && [ "$(wc -l < "$M/st/f")" = 4 ] && ok "6 classes, 4 filters" || ko "counts"
./tc-s1.sh set 4000 80 40 5 >/dev/null && ok "live set 4000k/80ms/40ms/5%" || ko "set"
./tc-s1.sh set 500 >/dev/null && ok "live set below 80% cell (rate<=ceil)" || ko "set 500"
grep -q "^cchg 1:30 .*rate 500kbit ceil 500kbit" "$M/st/q" && ok "1:30 rate clamped to ceil" || ko "clamp"
CELL_KBIT=12000 UE1_KBIT=99999 ./tc-s1.sh up >/dev/null && grep -q "^cls 1:30 .*ceil 12000kbit" "$M/st/q" && ok "UE1 ceil clamped to cell" || ko "ceil clamp"
./tc-s1.sh down >/dev/null; [ ! -s "$M/st/c" ] && ok "down empties state" || ko "down"
./tc-s1.sh down >/dev/null && ok "down twice ok" || ko "down twice"
UE1_IP= ./tc-s1.sh up >/dev/null 2>&1 && ko "missing UE1_IP accepted" || ok "missing UE1_IP rejected"
LOSS_PCT=1x ./tc-s1.sh up >/dev/null 2>&1 && ko "bad loss accepted" || ok "bad numeric rejected"
rm -rf "$M"; exit $f
