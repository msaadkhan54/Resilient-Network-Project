#!/usr/bin/env bash
# Failure injection.
# usage: inject.sh fail|restore access|link|site [silent|hard]
#   access : access router acc1 (current VRRP master) fails
#   link   : core link acc1 <-> core1 fails
#   site   : the whole primary data centre (dc1 + srv1) fails
# mode:
#   silent : the device stops forwarding but links stay up (dead router /
#            gray link failure). Neighbours must DETECT it with OSPF hellos,
#            BFD or VRRP adverts -> this is what the timers control.
#            A dead node = 100 % egress loss on all its interfaces (data plane
#            dead) + `docker pause` (control plane frozen). Pause alone is NOT
#            enough: it freezes processes, but the container's kernel would
#            keep forwarding packets and answering pings/ARP.
#   hard   : interface/carrier goes down; neighbours see link-down at once.
. "$(dirname "$0")/lib.sh"
ACT=${1:?}; SC=${2:?}; MODE=${3:-silent}

netem() { # node if on|off
  if [ "$3" = on ]; then dx "$1" tc qdisc replace dev "$2" root netem loss 100%
  else dx "$1" tc qdisc del dev "$2" root 2>/dev/null; true; fi
}
ifs() { # node up|down if...
  local n=$1 st=$2; shift 2; local s=""; for i in "$@"; do s+="ip link set $i $st; "; done
  dx "$n" sh -c "$s"
}
kill_node() { # node if... : black-hole every interface in one exec, then freeze it
  local n=$1; shift; local s=""
  for i in "$@"; do s+="tc qdisc replace dev $i root netem loss 100%; "; done
  dx "$n" sh -c "$s" && docker pause "$(c "$n")" >/dev/null
}
revive_node() { # node if...
  local n=$1; shift; local s=""
  for i in "$@"; do s+="tc qdisc del dev $i root 2>/dev/null; "; done
  docker unpause "$(c "$n")" >/dev/null 2>&1; dx "$n" sh -c "$s true"
}

case "$SC/$MODE/$ACT" in
  access/silent/fail)    kill_node acc1 eth1 eth2 eth3 ;;
  access/silent/restore) revive_node acc1 eth1 eth2 eth3 ;;
  access/hard/fail)      ifs acc1 down eth1 eth2 eth3 ;;
  access/hard/restore)   ifs acc1 up eth1 eth2 eth3 ;;

  link/silent/fail)      netem acc1 eth2 on  & netem core1 eth1 on  & wait ;;
  link/silent/restore)   netem acc1 eth2 off & netem core1 eth1 off & wait ;;
  link/hard/fail)        ifs acc1 down eth2 ;;
  link/hard/restore)     ifs acc1 up eth2 ;;

  site/silent/fail)      kill_node dc1 eth1 eth2 eth3 & kill_node srv1 eth1 & wait ;;
  site/silent/restore)   revive_node dc1 eth1 eth2 eth3 & revive_node srv1 eth1 & wait ;;
  site/hard/fail)        ifs dc1 down eth1 eth2 ;;
  site/hard/restore)     ifs dc1 up eth1 eth2 ;;
  *) die "usage: inject.sh fail|restore access|link|site [silent|hard]" ;;
esac
