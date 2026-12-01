#!/bin/sh
# usage: server-init.sh <SITE-NAME> <ip/prefix> <gateway>
SITE=$1
ip link set eth1 up
ip addr add "$2" dev eth1
ip route replace default via "$3" dev eth1
# Anycast service address, present at both sites
ip addr add 10.99.99.99/32 dev lo
# iperf3 server for throughput tests
iperf3 -s -D
# Small web service on the anycast IP showing which site answered
mkdir -p /srv/data /srv/www
echo "Served by $SITE ($(hostname))" > /srv/www/index.html
ln -sf /srv/data /srv/www/data
httpd -p 80 -h /srv/www
# rsync daemon (the DR site receives replicated files)
cat > /etc/rsyncd.conf <<CONF
uid = root
gid = root
use chroot = no
[data]
  path = /srv/data
  read only = false
  hosts allow = 10.0.0.0/8
CONF
rsync --daemon
exit 0
