#!/usr/bin/env bash
# Step 2/3 verification: OSPF neighbours, routing tables, ECMP, VRRP, virtual MAC.
. "$(dirname "$0")/lib.sh"
mkdir -p "$ROOT/results/verify"; OUT="$ROOT/results/verify"
for r in $ROUTERS; do
  log "$r: OSPF neighbours"; vty "$r" "show ip ospf neighbor"
done | tee "$OUT/ospf-neighbors.txt"
for r in acc1 core1 dc1; do
  log "$r: OSPF routes"; vty "$r" "show ip route ospf"
done | tee "$OUT/routes.txt"
log "VRRP status"
for r in acc1 acc2; do echo "$r: $(vrrp_state "$r")"; done | tee "$OUT/vrrp.txt"
[ "$(vrrp_impl)" = frr ] && vty acc1 "show vrrp $VRID" | tee -a "$OUT/vrrp.txt"
log "protodown state of the VRRP macvlan (backup must be protodown or have no VIP)"
for r in acc1 acc2; do echo "--- $r"; dx "$r" ip -d -br link show dev vrrp4-$VRID; dx "$r" ip -d link show dev vrrp4-$VRID | grep -o 'protodown [a-z]*' ; done | tee -a "$OUT/vrrp.txt"
log "end-to-end reachability from h1"
dx h1 ping -c 3 -i 0.2 10.20.20.10 | tail -2
dx h1 ping -c 3 -i 0.2 10.30.30.10 | tail -2
dx h1 curl -s --max-time 3 http://10.99.99.99/ || echo "anycast http failed"
dx h1 traceroute -n -w 1 -q 1 10.20.20.10 2>/dev/null || dx h1 sh -c "ip route get 10.20.20.10"
log "virtual MAC check: h1 ARP entry for the gateway $VIP"
dx h1 ip neigh flush dev eth1 >/dev/null 2>&1; dx h1 ping -c1 -W1 $VIP >/dev/null
MAC=$(dx h1 ip neigh show $VIP | awk '{print $5}')
EXPECT=$(printf '00:00:5e:00:01:%02x' $VRID)
if [ "$MAC" = "$EXPECT" ]; then log "OK: gateway MAC = $MAC (VRRP virtual MAC)"; else log "WARNING: gateway MAC = '$MAC', expected $EXPECT"; fi
log "capturing 5 s of VRRP adverts for Wireshark -> results/verify/vrrp-verify.pcap"
dx h1 timeout 5 tcpdump -i eth1 -U -w /tmp/vrrp-verify.pcap 'vrrp or arp' 2>/dev/null
docker cp "$(c h1):/tmp/vrrp-verify.pcap" "$OUT/vrrp-verify.pcap" >/dev/null
dx h1 tcpdump -r /tmp/vrrp-verify.pcap -n -e -c 3 vrrp 2>/dev/null
