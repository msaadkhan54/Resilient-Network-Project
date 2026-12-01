#!/bin/sh
# Create the macvlan device that FRR vrrpd uses to own the virtual MAC/IP.
# usage: vrrp-macvlan.sh <parent-if> <vrid> <vip/prefix>
PARENT=$1; VRID=$2; VIP=$3
DEV=vrrp4-$VRID
MAC=$(printf '00:00:5e:00:01:%02x' "$VRID")
ip link del "$DEV" 2>/dev/null
ip link add "$DEV" link "$PARENT"  type macvlan mode bridge
ip link set dev "$DEV" address "$MAC"
ip addr add "$VIP" dev "$DEV"
sysctl -qw net.ipv4.conf.$DEV.arp_ignore=1
sysctl -qw net.ipv4.conf.$DEV.rp_filter=0
ip link set dev "$DEV" up
# vrrpd picks up the new interface through zebra; nudge it by re-applying config
sleep 2
vtysh -c "configure terminal" -c "interface $PARENT" -c "vrrp $VRID shutdown" -c "no vrrp $VRID shutdown" >/dev/null 2>&1
exit 0
