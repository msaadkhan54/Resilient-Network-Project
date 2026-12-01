#!/usr/bin/env bash
# Optional feature: ECMP across the core.
#   on  : every core link cost 10 -> traffic load-shared over core1 and core2
#   off : deterministic primary path acc1 -> core1 -> dc1 (plan costs)
. "$(dirname "$0")/lib.sh"
MODE=${1:?usage: ecmp.sh on|off}
if [ "$MODE" = off ]; then
  log "restoring planned costs (regenerate from tools/gen_configs.py table)"
  for r in $ROUTERS; do
    cmds=("configure terminal")
    while read -r ifn cost; do cmds+=("interface $ifn" "ip ospf cost $cost" "exit"); done < <(
      awk '/^interface eth/{i=$2} /ip ospf cost/{print i, $4}' "$ROOT/configs/$r/frr.conf")
    vty "$r" "${cmds[@]}" >/dev/null
  done
else
  log "setting all router-to-router costs to 10 (ECMP)"
  for r in $ROUTERS; do
    cmds=("configure terminal"); for i in ${P2P[$r]}; do cmds+=("interface $i" "ip ospf cost 10" "exit"); done
    vty "$r" "${cmds[@]}" >/dev/null
  done
fi
sleep 3
for r in acc1 dc1; do log "$r routes to remote sites:"; vty "$r" "show ip route 10.20.20.0/24" "show ip route 10.10.10.0/24" | grep -E 'via|Routing entry'; done
