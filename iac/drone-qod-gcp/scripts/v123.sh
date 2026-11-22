#!/bin/bash
# Addresses are supplied by the environment (not committed): UPF_N3 (N3 loopback addr of the UPF), UE_SUBNET (UE pool CIDR), BOOSTER_HOST (booster/adapter host reachable from the UE netns), UE1_IP, APPKEY_FILE.
: "${UPF_N3:?set UPF_N3}" "${UE_SUBNET:=}" "${BOOSTER_HOST:=}"
# shellcheck disable=SC2086
# v123.sh pre|v1|v3|all   -- GCP session 1 verification V1-V3. Run as root ON vm-core-ran (copied there by deploy-s1.sh after apply).
# STATUS: NOT YET RUN ON A REAL KERNEL / REAL LAB. Checked with bash -n, shellcheck and DRY=1 only. Adapter calls assume the r5 layout
#   (adapter on ${BOOSTER_HOST}:8090 reachable from netns ue1, app key in ${APPKEY_FILE:-/etc/booster/appkey}, header X-Flow-Protocol: both) = ASSUMPTION to confirm in `pre`.
# DRY=1 prints the actions instead of running them. Never prints the app key or the UE IP into the artefacts (redacted).
set -u
export CELL_KBIT=${CELL_KBIT:-12000}; DRY=${DRY:-0}; SRV=${SRV:-${BOOSTER_HOST}}; API=${API:-http://${BOOSTER_HOST}:8090}; PORT=${PORT:-5210}; BPORT=${BPORT:-5202}
DIR=$(cd "$(dirname "$0")" && pwd); OUT=${OUT:-/var/log/lab/s1}; KEYF=${KEYF:-${APPKEY_FILE:-/etc/booster/appkey}}
DUR=${DUR:-30}; REPS=${REPS:-3}; CELL_KBIT=${CELL_KBIT:-12000}
export DRY
R(){ if [ "$DRY" = 1 ]; then echo "+ $*"; return 0; fi; "$@"; }
NS="ip netns exec ue1"  # intentionally unquoted (word split) where used
mkdir -p "$OUT"; chmod 700 "$OUT" 2>/dev/null
log(){ echo "$(date +%T) $*" | tee -a "$OUT/s1.log"; }
uepip(){ if [ "$DRY" = 1 ]; then echo ${UE1_IP}; else $NS ip -4 -o addr show oaitun_ue1 | awk '{print $4}' | cut -d/ -f1; fi; }
call(){ # call <METHOD> <path> [json]  -> prints "<http> <body>"
  local m=$1 p=$2 b=${3:-}
  if [ "$DRY" = 1 ]; then echo "+ curl -X $m $API$p ${b:+-d $b}" >&2; echo "200 {\"sessionId\":\"dry\",\"qosStatus\":\"AVAILABLE\"}"; return 0; fi
  $NS curl -s -m 10 -X "$m" -H "Authorization: Bearer $(cat "$KEYF")" -H 'Content-Type: application/json' -H 'X-Flow-Protocol: both' \
    ${b:+-d "$b"} -w '\n%{http_code}' "$API$p" | awk 'NR==1{b=$0;next}{print $0, b}'; }
mk_session(){ call POST /v1/qod/sessions "{\"applicationServer\":{\"ipv4Address\":\"$SRV/32\"},\"applicationServerPorts\":{\"ports\":[$PORT]},\"qosProfile\":\"QOS_E\",\"duration\":900}"; }
sid_of(){ sed -E 's/.*"sessionId":"([^"]*)".*/\1/'; }
wait_avail(){ local sid=$1 i; for i in $(seq 30); do
    if call GET "/v1/qod/sessions/$sid" | grep -q AVAILABLE; then return 0; fi; [ "$DRY" = 1 ] && return 0; sleep 1; done; return 1; }
del_session(){ call DELETE "/v1/qod/sessions/$1" | cut -d' ' -f1; }
tcstat(){ if [ "$DRY" = 1 ]; then echo "+ tc -s class show dev lo > $1"; else tc -s class show dev lo > "$1"; fi; }
guard(){ # VM-local only: allow UE->core test ports through the lab UE input guard (UE-IN, default-DROP for the UE pool). Removed by `guard close`; VM is destroyed anyway.
  local pr po
  for po in $PORT $BPORT; do for pr in tcp udp; do
    if [ "$1" = open ]; then R bash -c "iptables -C UE-IN -s ${UE_SUBNET} -p $pr --dport $po -j ACCEPT 2>/dev/null || iptables -I UE-IN 1 -s ${UE_SUBNET} -p $pr --dport $po -j ACCEPT"
    else R bash -c "iptables -D UE-IN -s ${UE_SUBNET} -p $pr --dport $po -j ACCEPT 2>/dev/null || true"; fi; done; done; }
congest(){ # on|off: UE1 bulk (QFI 1) UL + UL from ue2/ue3 if their netns exist
  if [ "$1" = on ]; then
    guard open; R pkill -x iperf3; R sleep 0
    R bash -c "iperf3 -s -B $SRV -p $BPORT -D; iperf3 -s -B $SRV -p $PORT -D"; R sleep 1
    R bash -c "$NS iperf3 -c $SRV -p $BPORT -P 4 -t 0 -i 0 >/dev/null 2>&1 &"
    for n in ue2 ue3; do [ -e /run/netns/$n ] || [ "$DRY" = 1 ] && R bash -c "ip netns exec $n iperf3 -c $SRV -p $BPORT -P 4 -t 0 -i 0 >/dev/null 2>&1 &"; done
    R sleep 5
  else R pkill -x iperf3; guard close; fi; }
run_udp(){ # run_udp <tag> <mbit>   (concurrent: N3 pcap, ping probe, iperf3 UDP UL) -> $OUT/<tag>.{json,ping,qfi.json}, tc stats pre/post
  local tag=$1 mb=$2 base="$OUT/$1" tp pp
  tcstat "$OUT/tc-$tag-pre.txt"
  if [ "$DRY" = 1 ]; then echo "+ tcpdump lo (N3) / ping probe / $NS iperf3 -c $SRV -p $PORT -u -b ${mb}M -t $DUR -J > $base.json"; else
    timeout $((DUR + 8)) tcpdump -i lo -s 128 -w "$base.pcap" "udp port 2152" 2>/dev/null & tp=$!
    timeout $((DUR + 8)) $NS ping -i 0.2 -I oaitun_ue1 "$SRV" 2>/dev/null | grep -E "time=" > "$base.ping" & pp=$!
    timeout $((DUR + 10)) $NS iperf3 -c "$SRV" -p "$PORT" -u -b "${mb}M" -t "$DUR" -J > "$base.json" 2>"$base.err"
    sleep 2; kill "$tp" "$pp" 2>/dev/null; wait "$tp" "$pp" 2>/dev/null
    python3 "$DIR/qfi_share.py" "$base.pcap" "$PORT" > "$base.qfi.json" 2>/dev/null; rm -f "$base.pcap"; fi
  tcstat "$OUT/tc-$tag-post.txt"; }
pre(){
  log "PRE: lab sanity"; R mkdir -p "$OUT"; chmod 700 "$OUT" 2>/dev/null
  [ "$DRY" = 1 ] || { $NS ip -4 -o addr show oaitun_ue1 | grep -q "inet " || { log "FAIL UE1 not attached"; exit 2; }
    [ "$(call GET /healthz 2>/dev/null | cut -d' ' -f1)" = 200 ] || log "WARN adapter /healthz not 200 from ue1 netns (check API)"; }
  [ "$DRY" = 1 ] || command -v tc >/dev/null || { log "FAIL tc missing"; exit 2; }
  if [ "$DRY" != 1 ]; then
    tc qdisc add dev lo root handle 9: htb || { log "FAIL htb unavailable"; exit 2; }; tc qdisc del dev lo root
    tc qdisc add dev lo root netem delay 1ms || { log "FAIL netem unavailable"; exit 2; }; tc qdisc del dev lo root
    log "kernel HTB+netem ok"; fi
  log "PRE ok (ue1 ip redacted)"; }
v1(){
  local ue; ue=$(uepip); log "V1/V2: tc up (cell ${CELL_KBIT}kbit, UE1 ceil ${CELL_KBIT}kbit), congestion on"
  UE1_IP="$ue" UE1_KBIT="$CELL_KBIT" bash "$DIR/tc-s1.sh" up >> "$OUT/s1.log" 2>&1
  congest on
  local mb rep sid out
  for mb in 3 4 5 6; do for rep in $(seq "$REPS"); do
    out=$(mk_session); sid=$(echo "$out" | sid_of); log "create QOS_E http=$(echo "$out" | cut -d' ' -f1) rate=${mb}M rep=$rep"
    wait_avail "$sid" || log "WARN session not AVAILABLE in 30 s"
    run_udp "v1-$mb-on-$rep" "$mb"; log "delete http=$(del_session "$sid")"; R sleep 6
  done; done
  for mb in 3 4 5 6; do for rep in $(seq "$REPS"); do run_udp "v1-$mb-off-$rep" "$mb"; done; done   # control: no session
  congest off; bash "$DIR/tc-s1.sh" down >> "$OUT/s1.log" 2>&1
  [ "$DRY" = 1 ] || python3 "$DIR/eval_s1.py" "$OUT"; }
v3(){
  local ue sid out i c; ue=$(uepip); log "V3 start (tc/congestion on)"
  UE1_IP="$ue" UE1_KBIT="$CELL_KBIT" bash "$DIR/tc-s1.sh" up >> "$OUT/s1.log" 2>&1; congest on
  out=$(mk_session); sid=$(echo "$out" | sid_of); wait_avail "$sid"
  c=$(call POST /v1/qod/sessions "{\"applicationServer\":{\"ipv4Address\":\"$SRV/32\"},\"applicationServerPorts\":{\"ports\":[$PORT]},\"qosProfile\":\"QOS_E\",\"duration\":900}" | cut -d' ' -f1)
  echo "V3a second_create_http=$c (expect 409)" | tee -a "$OUT/v3.txt"; del_session "$sid" >/dev/null; R sleep 6
  for i in 1 2 3 4 5; do      # (b) 5 cycles, pause >= 5 s, same attach
    out=$(mk_session); sid=$(echo "$out" | sid_of); wait_avail "$sid"; run_udp "v3b-$i" 4
    echo "V3b cycle=$i create_http=$(echo "$out" | cut -d' ' -f1) qfi=$(cat "$OUT/v3b-$i.qfi.json" 2>/dev/null) del=$(del_session "$sid")" | tee -a "$OUT/v3.txt"
    [ "$DRY" = 1 ] || { docker logs oai-gnb 2>&1 | tail -200 | grep -c -E "already exists|LCID already present|TBS" | sed 's/^/  gnb_error_lines=/' >> "$OUT/v3.txt"; }
    R sleep 6; done
  for i in $(seq 10); do     # (c) rapid, 1 s pause: record only
    out=$(mk_session); sid=$(echo "$out" | sid_of); R sleep 3
    echo "V3c cycle=$i create_http=$(echo "$out" | cut -d' ' -f1) qos=$(call GET "/v1/qod/sessions/$sid" | grep -o '"qosStatus":"[A-Z]*"') del=$(del_session "$sid")" | tee -a "$OUT/v3.txt"; R sleep 1; done
  log "V3d re-attach: manual-gated (booster-up.sh recover), then create again"
  R bash -c "MIMO=2 bash /opt/booster/booster-up.sh recover > $OUT/v3d-recover.out 2>&1"
  ue=$(uepip); guard open; out=$(mk_session); sid=$(echo "$out" | sid_of); wait_avail "$sid"
  echo "V3d after_reattach create_http=$(echo "$out" | cut -d' ' -f1) del=$(del_session "$sid")" | tee -a "$OUT/v3.txt"
  congest off; bash "$DIR/tc-s1.sh" down >> "$OUT/s1.log" 2>&1
  [ "$DRY" = 1 ] || docker logs "${ADAPTER_CONTAINER:?}" 2>&1 | sed -E 's/\b[0-9]{15}\b/<ID>/g' > "$OUT/adapter.win.log"; }
case "${1:-}" in pre) pre;; v1) pre; v1;; v3) pre; v3;; all) pre; v1; v3;;
  *) echo "usage: [DRY=1] $0 pre|v1|v3|all" >&2; exit 2;; esac
