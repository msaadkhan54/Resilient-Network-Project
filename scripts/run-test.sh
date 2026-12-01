#!/usr/bin/env bash
# One measured failover experiment.
# usage: run-test.sh <access|link|site> [silent|hard] [run-number]
# Uses the currently applied profile (see set-profile.sh).
#
# Timeline:  |--PRE s baseline--| FAIL |------POST s observe------| restore
# h1 sends ICMP every 10 ms (ping -D -O -i 0.01) and an iperf3 TCP flow, while
# tcpdump records VRRP adverts and every router logs kernel route changes.
. "$(dirname "$0")/lib.sh"
SC=${1:?usage: run-test.sh access|link|site [silent|hard] [run]}; MODE=${2:-silent}; RUN=${3:-1}
PROFILE=$(cat "$ROOT/results/.profile" 2>/dev/null || echo default)
INTERVAL=0.01
PRE=${PRE:-10}
case $PROFILE in default) POST=${POST:-60} ;; *) POST=${POST:-20} ;; esac
TOTAL=$((PRE + POST))
case $SC in site) TARGET=10.99.99.99 ;; *) TARGET=10.20.20.10 ;; esac
OUT="$ROOT/results/$PROFILE/$SC-$MODE/run$RUN"
rm -rf "$OUT"; mkdir -p "$OUT"

log "== test: scenario=$SC mode=$MODE profile=$PROFILE run=$RUN target=$TARGET =="
wait_converged 180
# make sure ARP/neighbour caches are warm and the flow takes the primary path
dx h1 ping -c 5 -i 0.2 -W 1 "$TARGET" >/dev/null || log "warning: pre-check ping lost packets"
dx h1 sh -c "ip route get $TARGET" > "$OUT/path.txt"

log "starting monitors"
for r in $ROUTERS; do
  dx "$r" sh -c ': > /tmp/frr.log; rm -f /tmp/route-monitor.log'
  dxd "$r" sh -c "timeout $((TOTAL + 8)) ip -ts monitor route > /tmp/route-monitor.log 2>&1"
done
dx h1 sh -c 'rm -f /tmp/ping.txt /tmp/iperf.txt /tmp/iperf.start /tmp/vrrp.pcap; pkill iperf3; pkill tcpdump; true'
dxd h1 sh -c "timeout $((TOTAL + 6)) tcpdump -i eth1 -U -w /tmp/vrrp.pcap 'vrrp or arp' 2>/dev/null"
sleep 1
dxd h1 sh -c "ping -D -O -n -i $INTERVAL -W 1 -w $TOTAL $TARGET > /tmp/ping.txt 2>&1"
dxd h1 sh -c "date +%s.%N > /tmp/iperf.start; iperf3 -c $TARGET -t $TOTAL -i 0.1 -b ${IPERF_BW:-200M} --forceflush --connect-timeout 3000 > /tmp/iperf.txt 2>&1"

sleep "$PRE"
log "injecting failure ($SC/$MODE)"
T_START=$(now)
"$ROOT/scripts/inject.sh" fail "$SC" "$MODE"
T_END=$(now)
log "failure injected (took $(awk "BEGIN{printf \"%.0f\", ($T_END-$T_START)*1000}") ms); observing for ${POST}s"
sleep "$POST"
sleep 4   # let ping/iperf finish and write their summaries

log "collecting data"
for f in ping.txt iperf.txt iperf.start vrrp.pcap; do docker cp "$(c h1):/tmp/$f" "$OUT/$f" >/dev/null 2>&1; done
dx h1 sh -c "tcpdump -r /tmp/vrrp.pcap -tt -n -e 2>/dev/null" > "$OUT/vrrp.txt" || true
for r in $ROUTERS; do
  # a paused router cannot be exec'ed into; its logs are collected after restore
  [ "$(docker inspect -f '{{.State.Paused}}' "$(c "$r")")" = true ] && continue
  docker cp "$(c "$r"):/tmp/route-monitor.log" "$OUT/route-$r.log" >/dev/null 2>&1
  docker cp "$(c "$r"):/tmp/frr.log" "$OUT/frr-$r.log" >/dev/null 2>&1
done

cat > "$OUT/meta.json" <<JSON
{"scenario":"$SC","mode":"$MODE","profile":"$PROFILE","run":$RUN,"target":"$TARGET",
 "interval":$INTERVAL,"pre":$PRE,"post":$POST,"t_inject_start":$T_START,"t_inject_end":$T_END,
 "vrrp_impl":"$(vrrp_impl)"}
JSON

log "restoring"
"$ROOT/scripts/inject.sh" restore "$SC" "$MODE"
for r in $ROUTERS; do
  [ -f "$OUT/frr-$r.log" ] || docker cp "$(c "$r"):/tmp/frr.log" "$OUT/frr-$r.log" >/dev/null 2>&1
done
python3 "$ROOT/analysis/analyze.py" "$OUT" || log "analysis failed (raw data kept in $OUT)"
