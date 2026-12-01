#!/usr/bin/env bash
# Optional feature: continuous file replication primary DC (srv1) -> DR (srv2) with rsync.
# usage: replicate.sh start [period-s=5] | stop | status | demo
. "$(dirname "$0")/lib.sh"
case ${1:-status} in
  start)
    P=${2:-5}
    dx srv1 sh -c 'pkill -f "[r]eplicate-loop"; true'
    echo "while true; do rsync -a --delete /srv/data/ rsync://10.30.30.10/data/ && date +%s > /tmp/last-sync; sleep $P; done" \
      | docker exec -i "$(c srv1)" sh -c 'cat > /tmp/replicate-loop.sh'
    dxd srv1 sh /tmp/replicate-loop.sh
    log "replication running every ${P}s (srv1:/srv/data -> srv2:/srv/data)" ;;
  stop)   dx srv1 sh -c 'pkill -f "[r]eplicate-loop"; true'; log "replication stopped" ;;
  status)
    echo "last sync: $(dx srv1 cat /tmp/last-sync 2>/dev/null || echo never)"
    echo "srv1 files: $(dx srv1 sh -c 'ls /srv/data | wc -l')  srv2 files: $(dx srv2 sh -c 'ls /srv/data | wc -l')" ;;
  demo)
    "$0" start 2
    for i in 1 2 3; do dx srv1 sh -c "echo 'order #$i created at \$(date)' > /srv/data/order-$i.txt"; done
    sleep 4; "$0" status
    log "fetching through the anycast service IP (primary DC answers)"
    dx h1 curl -s http://10.99.99.99/ ; dx h1 curl -s http://10.99.99.99/data/order-3.txt
    log "failing the whole primary site"; "$ROOT/scripts/inject.sh" fail site hard
    sleep 6
    log "same anycast IP now answered by the DR site, with replicated data"
    dx h1 curl -s --max-time 3 http://10.99.99.99/ ; dx h1 curl -s --max-time 3 http://10.99.99.99/data/order-3.txt
    "$ROOT/scripts/inject.sh" restore site hard ;;
esac
