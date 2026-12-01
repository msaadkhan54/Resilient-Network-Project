#!/usr/bin/env bash
# Shared helpers for all lab scripts. Source it: . "$(dirname "$0")/lib.sh"
set -o pipefail
LAB=resnet
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROUTERS="acc1 acc2 core1 core2 dc1 dr1"
VRID=10
VIP=10.10.10.1

# Router-to-router (OSPF point-to-point) interfaces per router
declare -A P2P=(
  [acc1]="eth2 eth3" [acc2]="eth2 eth3"
  [core1]="eth1 eth2 eth3 eth4 eth5" [core2]="eth1 eth2 eth3 eth4 eth5"
  [dc1]="eth1 eth2" [dr1]="eth1 eth2"
)
# Expected number of Full OSPF adjacencies per router
declare -A NBRS=([acc1]=2 [acc2]=2 [core1]=5 [core2]=5 [dc1]=2 [dr1]=2)

c()    { echo "clab-$LAB-$1"; }
dx()   { local n=$1; shift; docker exec "$(c "$n")" "$@"; }
dxd()  { local n=$1; shift; docker exec -d "$(c "$n")" "$@"; }
vty()  { local n=$1; shift; local a=(); for x in "$@"; do a+=(-c "$x"); done; dx "$n" vtysh "${a[@]}"; }
now()  { date +%s.%N; }
log()  { printf '\e[1;34m[%s]\e[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
die()  { printf '\e[1;31mERROR:\e[0m %s\n' "$*" >&2; exit 1; }

vrrp_impl() { cat "$ROOT/results/.vrrp_impl" 2>/dev/null || echo frr; }

# Prints Master / Backup / Initialize for an access router
vrrp_state() {
  if [ "$(vrrp_impl)" = keepalived ]; then
    if dx "$1" ip -4 addr show dev vrrp4-$VRID 2>/dev/null | grep -q "$VIP"; then echo Master; else echo Backup; fi
  else
    vty "$1" "show vrrp $VRID" 2>/dev/null | awk -F'  +' '/Status \(v4\)/{print $NF; exit}' | tr -d ' '
  fi
}

full_nbrs() { vty "$1" "show ip ospf neighbor" 2>/dev/null | grep -c "Full/" ; }

# Wait until every router has all its adjacencies Full and acc1 is VRRP master
wait_converged() {
  local timeout=${1:-180} t0=$SECONDS ok r
  while :; do
    ok=1
    for r in $ROUTERS; do
      [ "$(full_nbrs "$r")" -ge "${NBRS[$r]}" ] || { ok=0; break; }
    done
    [ $ok = 1 ] && [ "$(vrrp_state acc1)" = Master ] && [ "$(vrrp_state acc2)" = Backup ] && break
    [ $((SECONDS - t0)) -gt "$timeout" ] && { echo; die "network did not converge within ${timeout}s (check: ./scripts/verify.sh)"; }
    printf '.'; sleep 1
  done
  echo; log "converged (all OSPF adjacencies Full, acc1=VRRP Master) in $((SECONDS - t0))s"
}
