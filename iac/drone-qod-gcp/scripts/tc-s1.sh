#!/bin/bash
# Addresses are supplied by the environment (not committed): UPF_N3 (N3 loopback addr of the UPF), UE_SUBNET (UE pool CIDR), BOOSTER_HOST (booster/adapter host reachable from the UE netns), UE1_IP, APPKEY_FILE.
: "${UPF_N3:?set UPF_N3}" "${UE_SUBNET:=}" "${BOOSTER_HOST:=}"
# tc-s1.sh up|set|down|status   -- per-UE UL HTB tree per QFI + netem for GCP session 1 (V1-V3). Run as root on vm-core-ran.
# STATUS: NOT YET RUN ON A REAL KERNEL (box kernel has no HTB/netem). Verified only with bash -n, shellcheck, DRY=1 and tests/mock-tc.sh.
# Env: DEV=lo (N3 GTP-U UPF ${UPF_N3} <-> gNB), UE1_IP (required for up; inner IPv4 of UE1), CELL_KBIT=12000, UE1_KBIT=12000,
#      DELAY_MS=0 JITTER_MS=0 LOSS_PCT=0, DRY=1 prints tc commands instead of running them.
# Tree (UL = gNB->UPF, dst ${UPF_N3} udp dport 2152; GTP-U: QFI byte @42, inner IPv4 proto @53, inner src @56):
#   1:    htb default 99          1:99 40gbit (everything else on lo unshaped, DL not shaped)
#   1:2   cell  rate=ceil=CELL
#   1:30  UE1   rate 80% CELL, ceil UE1_KBIT, prio 0   -> 1:31 QFI!=1 (QoD)  prio 0, netem 31:
#                                                      -> 1:32 QFI==1 (bulk) prio 1, netem 32:
#   1:40  other UEs rate 20% CELL, ceil CELL, prio 1 (pfifo)
# Filters (u32, prio order): 1 UE1+inner ICMP ->1:31 ; 2 UE1+QFI==1 ->1:32 ; 3 UE1 any ->1:31 ; 4 any other UL ->1:40
set -u
DEV=${DEV:-lo}; CELL_KBIT=${CELL_KBIT:-12000}; UE1_KBIT=${UE1_KBIT:-$CELL_KBIT}
DELAY_MS=${DELAY_MS:-0}; JITTER_MS=${JITTER_MS:-0}; LOSS_PCT=${LOSS_PCT:-0}; DRY=${DRY:-0}
T(){ if [ "$DRY" = 1 ]; then echo "tc $*"; else tc "$@"; fi; }
hexip(){ local a b c d IFS=.; read -r a b c d <<<"$1"; printf '0x%02x%02x%02x%02x' "$a" "$b" "$c" "$d"; }
min(){ [ "$1" -le "$2" ] && echo "$1" || echo "$2"; }
pct(){ awk -v c="$1" -v p="$2" 'BEGIN{r=int(c*p/100); if(r<1)r=1; print r}'; }
netem_args(){ local a="limit 1000"
  [ "$DELAY_MS" != 0 ] && a="$a delay ${DELAY_MS}ms ${JITTER_MS}ms"
  [ "$LOSS_PCT" != 0 ] && a="$a loss ${LOSS_PCT}%"
  echo "$a"; }
num(){ case "$2" in ''|*[!0-9.]*) echo "bad $1: '$2'" >&2; exit 2;; esac; }
down(){ T qdisc del dev "$DEV" root 2>/dev/null || true; }
up(){
  [ -n "${UE1_IP:-}" ] || { echo "UE1_IP required" >&2; exit 2; }
  case "$UE1_IP" in *[!0-9.]*|'') echo "bad UE1_IP" >&2; exit 2;; esac
  num CELL_KBIT "$CELL_KBIT"; num UE1_KBIT "$UE1_KBIT"; num DELAY_MS "$DELAY_MS"; num JITTER_MS "$JITTER_MS"; num LOSS_PCT "$LOSS_PCT"
  [ "$UE1_KBIT" -le "$CELL_KBIT" ] || UE1_KBIT=$CELL_KBIT
  down   # idempotent: always rebuild from scratch
  local ue1 c u uq ub r30
  ue1=$(hexip "$UE1_IP"); c=$CELL_KBIT; u=$UE1_KBIT; uq=$(pct "$u" 80); ub=$(pct "$u" 20); r30=$(min "$(pct "$c" 80)" "$u")
  T qdisc add dev "$DEV" root handle 1: htb default 99 r2q 100
  T class add dev "$DEV" parent 1: classid 1:99 htb rate 40gbit
  T class add dev "$DEV" parent 1: classid 1:2 htb rate "${c}kbit" ceil "${c}kbit"
  T class add dev "$DEV" parent 1:2 classid 1:30 htb rate "${r30}kbit" ceil "${u}kbit" prio 0
  T class add dev "$DEV" parent 1:30 classid 1:31 htb rate "${uq}kbit" ceil "${u}kbit" prio 0
  T class add dev "$DEV" parent 1:30 classid 1:32 htb rate "${ub}kbit" ceil "${u}kbit" prio 1
  T class add dev "$DEV" parent 1:2 classid 1:40 htb rate "$(pct "$c" 20)kbit" ceil "${c}kbit" prio 1
  # shellcheck disable=SC2046
  T qdisc add dev "$DEV" parent 1:31 handle 31: netem $(netem_args)
  # shellcheck disable=SC2046
  T qdisc add dev "$DEV" parent 1:32 handle 32: netem $(netem_args)
  T qdisc add dev "$DEV" parent 1:40 handle 40: pfifo limit 300
  local UL="match ip dst ${UPF_N3}/32 match ip protocol 17 0xff match ip dport 2152 0xffff"
  local UE="match u32 $ue1 0xffffffff at 56"
  # shellcheck disable=SC2086
  T filter add dev "$DEV" parent 1: prio 1 protocol ip u32 $UL $UE match u8 0x01 0xff at 53 flowid 1:31
  # shellcheck disable=SC2086
  T filter add dev "$DEV" parent 1: prio 2 protocol ip u32 $UL $UE match u8 0x01 0x3f at 42 flowid 1:32
  # shellcheck disable=SC2086
  T filter add dev "$DEV" parent 1: prio 3 protocol ip u32 $UL $UE flowid 1:31
  # shellcheck disable=SC2086
  T filter add dev "$DEV" parent 1: prio 4 protocol ip u32 $UL flowid 1:40
  echo "tc-s1 up dev=$DEV cell=${c}kbit ue1=${u}kbit delay=${DELAY_MS}ms loss=${LOSS_PCT}%"
}
set_(){ # live change, no reset: set_ <ue1_kbit> [delay_ms] [jitter_ms] [loss_pct]
  UE1_KBIT=${1:-$UE1_KBIT}; DELAY_MS=${2:-$DELAY_MS}; JITTER_MS=${3:-$JITTER_MS}; LOSS_PCT=${4:-$LOSS_PCT}
  num UE1_KBIT "$UE1_KBIT"; num DELAY_MS "$DELAY_MS"; num JITTER_MS "$JITTER_MS"; num LOSS_PCT "$LOSS_PCT"
  [ "$UE1_KBIT" -le "$CELL_KBIT" ] || UE1_KBIT=$CELL_KBIT
  local u=$UE1_KBIT
  T class change dev "$DEV" parent 1:2 classid 1:30 htb rate "$(min "$(pct "$CELL_KBIT" 80)" "$u")kbit" ceil "${u}kbit" prio 0
  T class change dev "$DEV" parent 1:30 classid 1:31 htb rate "$(pct "$u" 80)kbit" ceil "${u}kbit" prio 0
  T class change dev "$DEV" parent 1:30 classid 1:32 htb rate "$(pct "$u" 20)kbit" ceil "${u}kbit" prio 1
  for h in 31 32; do
    # shellcheck disable=SC2046
    T qdisc change dev "$DEV" parent 1:$h handle $h: netem $(netem_args)
  done
}
status(){ T -s class show dev "$DEV"; T -s qdisc show dev "$DEV"; T filter show dev "$DEV" parent 1:; }
case "${1:-}" in up) up;; set) shift; set_ "$@";; down) down;; status) status;;
  *) echo "usage: [UE1_IP=..] [DRY=1] $0 up | set <ue1_kbit> [delay_ms jitter_ms loss_pct] | down | status" >&2; exit 2;; esac
