#!/bin/bash
# Mock `tc` (state machine in $MOCK_STATE dir): rejects invalid parents/duplicates/unknown classes so tc-s1.sh logic is checked without a kernel.
S=${MOCK_STATE:?}; mkdir -p "$S"; touch "$S/q" "$S/c" "$S/f"
a=("$@"); obj=${a[0]}; verb=${a[1]}
get(){ local k=$1 i; for ((i=0;i<${#a[@]};i++)); do [ "${a[i]}" = "$k" ] && { echo "${a[i+1]}"; return; }; done; }
case "$obj $verb" in
 "qdisc del") if [ "$(get parent)" = "" ] && [[ " ${a[*]} " == *" root "* ]]; then : > "$S/q"; : > "$S/c"; : > "$S/f"; exit 0; fi; exit 2;;
 "qdisc add") p=$(get parent); [[ " ${a[*]} " == *" root "* ]] && p=root; h=$(get handle)
   [ "$p" = root ] && { [ -s "$S/q" ] && { echo "mock: root exists" >&2; exit 2; }; echo "root $h" >> "$S/q"; exit 0; }
   grep -q "^$p\$" "$S/c" || { echo "mock: parent class $p missing" >&2; exit 2; }
   grep -q "^qd $p " "$S/q" && { echo "mock: qdisc on $p exists" >&2; exit 2; }; echo "qd $p $h ${a[*]:6}" >> "$S/q";;
 "qdisc change") p=$(get parent); grep -q "^qd $p " "$S/q" || { echo "mock: no qdisc on $p" >&2; exit 2; }; echo "chg $p ${a[*]:6}" >> "$S/q";;
 "class add") id=$(get classid); p=$(get parent); [ "$p" = "1:" ] || grep -q "^$p\$" "$S/c" || { echo "mock: parent $p missing" >&2; exit 2; }
   grep -q "^$id\$" "$S/c" && { echo "mock: class $id exists" >&2; exit 2; }; echo "$id" >> "$S/c"; echo "cls $id $p ${a[*]:6}" >> "$S/q";;
 "class change") id=$(get classid); grep -q "^$id\$" "$S/c" || { echo "mock: class $id missing" >&2; exit 2; }; echo "cchg $id ${a[*]:6}" >> "$S/q";;
 "filter add") fl=$(get flowid); grep -q "^$fl\$" "$S/c" || { echo "mock: flowid $fl missing" >&2; exit 2; }; echo "flt $(get prio) $fl" >> "$S/f";;
 *) ;;
esac
