#!/usr/bin/env bash
# Apply a failure-detection profile to the whole network.
#   default : OSPF hello 10 s / dead 40 s, no BFD,  VRRP advert 1000 ms
#   tuned   : OSPF hello  1 s / dead  4 s, no BFD,  VRRP advert  300 ms
#   bfd     : OSPF hello 10 s / dead 40 s + BFD 100 ms x3 (300 ms), VRRP advert 100 ms
# usage: set-profile.sh default|tuned|bfd
. "$(dirname "$0")/lib.sh"
P=${1:?usage: set-profile.sh default|tuned|bfd}
case $P in
  default) HELLO=10; DEAD=40; BFD=no;  ADV=1000 ;;
  tuned)   HELLO=1;  DEAD=4;  BFD=no;  ADV=300  ;;
  bfd)     HELLO=10; DEAD=40; BFD=yes; ADV=100  ;;
  *) die "unknown profile $P" ;;
esac
log "applying profile '$P' (hello=${HELLO}s dead=${DEAD}s bfd=$BFD vrrp-advert=${ADV}ms)"
for r in $ROUTERS; do
  cmds=("configure terminal")
  for i in ${P2P[$r]}; do
    cmds+=("interface $i" "ip ospf hello-interval $HELLO" "ip ospf dead-interval $DEAD")
    if [ $BFD = yes ]; then cmds+=("ip ospf bfd" "ip ospf bfd profile fast"); else cmds+=("no ip ospf bfd"); fi
    cmds+=("exit")
  done
  vty "$r" "${cmds[@]}" >/dev/null &
done
docker exec clab-resnet-acc1 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24
docker exec clab-resnet-acc2 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24
wait
# VRRP advertisement interval (FRR takes ms, keepalived takes seconds)
if [ "$(vrrp_impl)" = frr ]; then
  for r in acc1 acc2; do vty "$r" "configure terminal" "interface eth1" "vrrp $VRID advertisement-interval $ADV" >/dev/null; done
else
  for r in acc1 acc2; do
    dx "$r" sh -c "sed 's/advert_int .*/advert_int $(awk "BEGIN{print $ADV/1000}")/' /etc/keepalived/keepalived.conf > /tmp/keepalived.conf && kill -HUP \$(cat /run/keepalived.pid 2>/dev/null || pidof keepalived | cut -d' ' -f1)"
  done
fi
echo "$P" > "$ROOT/results/.profile"
# Hello changes are applied one side at a time; adjacencies may bounce. Wait.
docker exec clab-resnet-acc1 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24
docker exec clab-resnet-acc2 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24
wait_converged 180
sleep 3
