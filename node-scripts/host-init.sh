#!/bin/sh
# usage: host-init.sh <ip/prefix> <gateway>
ip link set eth1 up
ip addr add "$1" dev eth1
# Replace the containerlab management default route: all lab traffic must
# use the VRRP virtual gateway.
ip route replace default via "$2" dev eth1
exit 0
