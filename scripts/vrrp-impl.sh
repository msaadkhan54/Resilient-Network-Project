#!/usr/bin/env bash
# Switch VRRP implementation between FRR vrrpd (default) and keepalived.
# keepalived is a fallback for kernels where FRR cannot protodown the macvlan.
# usage: vrrp-impl.sh frr|keepalived
. "$(dirname "$0")/lib.sh"
IMPL=${1:?usage: vrrp-impl.sh frr|keepalived}
for r in acc1 acc2; do
  if [ "$IMPL" = keepalived ]; then
    vty "$r" "configure terminal" "interface eth1" "no vrrp $VRID" >/dev/null
    dx "$r" ip link del vrrp4-$VRID 2>/dev/null
    dx "$r" sh -c "cp /etc/keepalived/keepalived.conf /tmp/keepalived.conf; keepalived -f /tmp/keepalived.conf -p /run/keepalived.pid"
  else
    dx "$r" sh -c 'kill $(cat /run/keepalived.pid) 2>/dev/null; sleep 1; ip link del vrrp4-10 2>/dev/null; true'
    dx "$r" sh /opt/resnet/vrrp-macvlan.sh eth1 $VRID $VIP/24
    PRIO=$([ $r = acc1 ] && echo 200 || echo 100)
    vty "$r" "configure terminal" "interface eth1" "vrrp $VRID version 3" "vrrp $VRID priority $PRIO" \
        "vrrp $VRID advertisement-interval 1000" "vrrp $VRID ip $VIP" >/dev/null
  fi
done
echo "$IMPL" > "$ROOT/results/.vrrp_impl"
sleep 5
for r in acc1 acc2; do echo "$r: $(vrrp_state $r)"; done
log "re-apply your timer profile: ./scripts/set-profile.sh $(cat "$ROOT/results/.profile")"
