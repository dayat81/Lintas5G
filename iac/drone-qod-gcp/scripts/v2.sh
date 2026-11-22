#!/bin/bash
# Addresses are supplied by the environment (not committed): UPF_N3 (N3 loopback addr of the UPF), UE_SUBNET (UE pool CIDR), BOOSTER_HOST (booster/adapter host reachable from the UE netns), UE1_IP, APPKEY_FILE.
: "${UPF_N3:?set UPF_N3}" "${UE_SUBNET:=}" "${BOOSTER_HOST:=}"
# v2.sh [pre|run]   -- GCP session 2: V1 control vs QoD ON under HEAVY congestion. Run as root ON vm-core-ran. Derived from v123.sh (S1 proved tc-s1.sh, adapter calls, guard rules).
# Congestion: UE1 UDP flood on the default QFI (FLOOD_MBIT x FLOOD_STREAMS, well above the 12 Mbit cell) -> bulk class 1:32. QoD test flow (QOS_E, ports $PORT,$PORT2) -> prio0 class 1:31.
# RTT: UDP echo probe on $PORT2 (same QoD session/QFI as the test flow; ICMP would bypass bulk via the keepalive filter).
set -u
SRV=${BOOSTER_HOST}; API=http://${BOOSTER_HOST}:8090; PORT=5210; PORT2=5211; BPORT=5202; KEYF=${APPKEY_FILE:-/etc/booster/appkey}
DIR=$(cd "$(dirname "$0")" && pwd); OUT=${OUT:-/var/log/lab/s2}; DUR=${DUR:-30}; REPS=${REPS:-3}; CELL_KBIT=${CELL_KBIT:-12000}
FLOOD_MBIT=${FLOOD_MBIT:-15}; FLOOD_STREAMS=${FLOOD_STREAMS:-2}; RATES=${RATES:-"4 5"}
NS="ip netns exec ue1"; mkdir -p "$OUT"; chmod 700 "$OUT"
log(){ echo "$(date +%T) $*" | tee -a "$OUT/s2.log"; }
call(){ local m=$1 p=$2 b=${3:-}; $NS curl -s -m 10 -X "$m" -H "Authorization: Bearer $(cat $KEYF)" -H 'Content-Type: application/json' -H 'X-Flow-Protocol: both' ${b:+-d "$b"} -w '\n%{http_code}' "$API$p" | awk 'NR==1{b=$0;next}{print $0, b}'; }
mk_session(){ call POST /v1/qod/sessions "{\"applicationServer\":{\"ipv4Address\":\"$SRV/32\"},\"applicationServerPorts\":{\"ports\":[$PORT,$PORT2]},\"qosProfile\":\"QOS_E\",\"duration\":900}"; }
sid_of(){ sed -E 's/.*"sessionId":"([^"]*)".*/\1/'; }
wait_avail(){ local i; for i in $(seq 30); do call GET "/v1/qod/sessions/$1" | grep -q AVAILABLE && return 0; sleep 1; done; return 1; }
guard(){ local pr po; for po in $PORT $PORT2 $BPORT; do for pr in tcp udp; do
    if [ "$1" = open ]; then iptables -C UE-IN -s ${UE_SUBNET} -p $pr --dport $po -j ACCEPT 2>/dev/null || iptables -I UE-IN 1 -s ${UE_SUBNET} -p $pr --dport $po -j ACCEPT
    else iptables -D UE-IN -s ${UE_SUBNET} -p $pr --dport $po -j ACCEPT 2>/dev/null || true; fi; done; done; }
tcstat(){ tc -s class show dev lo > "$1"; }
flood(){ if [ "$1" = on ]; then pkill -x iperf3; pkill -f udp_echo.py; sleep 1
    iperf3 -s -B $SRV -p $BPORT -D; iperf3 -s -B $SRV -p $PORT -D; (setsid python3 "$DIR/udp_echo.py" $SRV $PORT2 >/dev/null 2>&1 &); sleep 1
    ($NS iperf3 -c $SRV -p $BPORT -u -b "${FLOOD_MBIT}M" -P "$FLOOD_STREAMS" -t 0 -i 0 >/dev/null 2>&1 &); sleep 6
  else pkill -x iperf3; pkill -f udp_echo.py; fi; }
refresh(){ # S2 lesson: flood can drop the UE (ran-guard RAN restart -> new UE IP/netns): re-point the tc filter and restart the flood before every run
  local i ue; for i in $(seq 60); do ue=$($NS ip -4 -o addr show oaitun_ue1 2>/dev/null | awk '{print $4}' | cut -d/ -f1); [ -n "$ue" ] && break; sleep 2; done
  [ -n "$ue" ] || { log "FAIL UE down"; return 1; }
  if [ "$ue" != "${CUR_UE:-}" ] || [ "$(stat -L -c %i /run/netns/ue1)" != "${CUR_NS:-}" ]; then log "refresh: UE IP/netns changed -> tc up + flood restart"
    UE1_IP=$ue UE1_KBIT=$CELL_KBIT CELL_KBIT=$CELL_KBIT bash "$DIR/tc-s1.sh" up >> "$OUT/s2.log" 2>&1; flood on; CUR_UE=$ue; CUR_NS=$(stat -L -c %i /run/netns/ue1); fi; }
run(){ # run <tag> <mbit>
  refresh || return 1
  local tag=$1 mb=$2 b="$OUT/$1"; tcstat "$OUT/tc-$tag-pre.txt"
  timeout $((DUR + 8)) tcpdump -i lo -s 128 -w "$b.pcap" "udp port 2152" 2>/dev/null & local tp=$!
  $NS python3 "$DIR/udp_probe.py" $SRV $PORT2 "$DUR" 20 > "$b.probe.json" 2>"$b.probe.err" & local pp=$!
  timeout $((DUR + 10)) $NS iperf3 -c $SRV -p $PORT -u -b "${mb}M" -t "$DUR" -J > "$b.json" 2>"$b.err"
  wait $pp; sleep 1; kill $tp 2>/dev/null; wait $tp 2>/dev/null
  python3 "$DIR/qfi_share.py" "$b.pcap" $PORT > "$b.qfi.json" 2>/dev/null; rm -f "$b.pcap"; tcstat "$OUT/tc-$tag-post.txt"; }
pre(){ $NS ip -4 -o addr show oaitun_ue1 | grep -q "inet " || { log "FAIL UE1 not attached"; exit 2; }
  [ "$(call GET /healthz | cut -d' ' -f1)" = 200 ] || log "WARN backend healthz not 200"; log "PRE ok"; }
main(){ pre; local ue mb rep sid out i; ue=$($NS ip -4 -o addr show oaitun_ue1 | awk '{print $4}' | cut -d/ -f1)
  guard open; CUR_UE=; CUR_NS=; refresh; log "flood on ${FLOOD_STREAMS}x${FLOOD_MBIT}M, cell ${CELL_KBIT}kbit"
  for mb in $RATES; do for rep in $(seq "$REPS"); do run "c-$mb-off-$rep" "$mb"; log "control $mb M rep $rep done"; done; done
  for mb in $RATES; do for rep in $(seq "$REPS"); do
    refresh; out=$(mk_session); for i in 1 2 3; do echo "$out" | grep -q "^201" && break; sleep 5; out=$(mk_session); done; sid=$(echo "$out" | sid_of); log "create QOS_E http=$(echo "$out" | cut -d' ' -f1) $mb M rep $rep"; wait_avail "$sid" || log "WARN not AVAILABLE"
    run "c-$mb-on-$rep" "$mb"; log "delete http=$(call DELETE "/v1/qod/sessions/$sid" | cut -d' ' -f1)"; sleep 6; done; done
  flood off; bash "$DIR/tc-s1.sh" down >> "$OUT/s2.log" 2>&1; guard close; log "S2 DONE"; }
case "${1:-run}" in pre) pre;; run) main;; *) echo "usage: $0 pre|run" >&2; exit 2;; esac
