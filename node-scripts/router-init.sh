#!/bin/sh
# Runs inside every FRR router after containerlab has attached the links.
sysctl -qw net.ipv4.ip_forward=1
# Asymmetric paths happen during failover; do not let rp_filter drop them.
for k in all default; do
  sysctl -qw net.ipv4.conf.$k.rp_filter=0
  # Required for VRRP with macvlan: only answer ARP for addresses on the
  # receiving interface, so the parent never answers for the virtual IP.
  sysctl -qw net.ipv4.conf.$k.arp_ignore=1
  sysctl -qw net.ipv4.conf.$k.arp_announce=2
done
for i in $(ls /sys/class/net); do
  sysctl -qw net.ipv4.conf.$i.rp_filter=0 2>/dev/null
  sysctl -qw net.ipv4.conf.$i.arp_ignore=1 2>/dev/null
  sysctl -qw net.ipv4.conf.$i.arp_announce=2 2>/dev/null
done
touch /tmp/frr.log && chmod 666 /tmp/frr.log
exit 0
