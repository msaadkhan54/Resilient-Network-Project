#!/bin/sh
# Turn this container into a plain L2 learning switch (Linux bridge, no STP).
ip link add br0 type bridge
ip link set br0 type bridge stp_state 0 forward_delay 0
for p in "$@"; do ip link set "$p" master br0; ip link set "$p" up; done
ip link set br0 up
# Forward VRRP multicast to every port (no IGMP snooping filtering)
echo 0 > /sys/class/net/br0/bridge/multicast_snooping 2>/dev/null
exit 0
