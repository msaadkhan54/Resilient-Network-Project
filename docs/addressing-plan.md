# Addressing Plan & Topology

```
                 h1  10.10.10.100  (default gw = VIP 10.10.10.1)
                  |
                 sw  (L2 bridge, user LAN 10.10.10.0/24)
               /    \
      eth1 acc1      acc2 eth1         VRRP VRID 10, VIP 10.10.10.1
      eth2/  eth3\  /eth2  \eth3       acc1 = Master (prio 200), acc2 = Backup (prio 100)
          |       \/        |
          |       /\        |         OSPF area 0 (all router links)
      eth1|  eth2/  \eth1   |eth2
        core1 ---eth5--- core2
      eth3|  eth4\  /eth3  |eth4
          |       \/        |
          |       /\        |
      eth1|  eth1/  \eth2   |eth2
         dc1             dr1
      eth3|               |eth3
         srv1            srv2
   10.20.20.10       10.30.30.10
     Primary DC        DR site      anycast 10.99.99.99 on both (DC preferred)
```

Interface map

| Node  | eth1         | eth2        | eth3        | eth4      | eth5      |
|-------|--------------|-------------|-------------|-----------|-----------|
| acc1  | LAN (sw)     | core1       | core2       |           |           |
| acc2  | LAN (sw)     | core1       | core2       |           |           |
| core1 | acc1         | acc2        | dc1         | dr1       | core2     |
| core2 | acc1         | acc2        | dc1         | dr1       | core1     |
| dc1   | core1        | core2       | srv1        |           |           |
| dr1   | core1        | core2       | srv2        |           |           |
| sw    | h1           | acc1        | acc2        |           |           |

## Subnets

| Segment            | Subnet          | Addresses                                            |
|--------------------|-----------------|------------------------------------------------------|
| User LAN           | 10.10.10.0/24   | VIP .1 (VRID 10, vMAC 00:00:5e:00:01:0a), acc1 .2, acc2 .3, h1 .100 |
| acc1 – core1       | 10.0.0.0/30     | acc1 .1, core1 .2                                    |
| acc1 – core2       | 10.0.0.4/30     | acc1 .5, core2 .6                                    |
| acc2 – core1       | 10.0.0.8/30     | acc2 .9, core1 .10                                   |
| acc2 – core2       | 10.0.0.12/30    | acc2 .13, core2 .14                                  |
| core1 – core2      | 10.0.0.16/30    | core1 .17, core2 .18                                 |
| core1 – dc1        | 10.0.0.20/30    | core1 .21, dc1 .22                                   |
| core2 – dc1        | 10.0.0.24/30    | core2 .25, dc1 .26                                   |
| core1 – dr1        | 10.0.0.28/30    | core1 .29, dr1 .30                                   |
| core2 – dr1        | 10.0.0.32/30    | core2 .33, dr1 .34                                   |
| Primary DC         | 10.20.20.0/24   | dc1 .1, srv1 .10                                     |
| DR site            | 10.30.30.0/24   | dr1 .1, srv2 .10                                     |
| Anycast service    | 10.99.99.99/32  | lo on srv1 and srv2                                  |
| Router loopbacks   | 10.255.0.0/24   | acc1 .1, acc2 .2, core1 .11, core2 .12, dc1 .21, dr1 .31 (also OSPF router-id) |
| Management (clab)  | 172.20.20.0/24  | eth0 on every node, never in OSPF                    |

## OSPF link costs (default = deterministic primary path)

| Link          | Cost (normal) | Cost (ECMP mode) |
|---------------|---------------|------------------|
| acc1 – core1  | 10            | 10               |
| acc1 – core2  | 20            | 10               |
| acc2 – core1  | 30            | 10               |
| acc2 – core2  | 30            | 10               |
| core1 – core2 | 10            | 10               |
| core1 – dc1   | 10            | 10               |
| core2 – dc1   | 20            | 10               |
| core1 – dr1   | 10            | 10               |
| core2 – dr1   | 20            | 10               |

In normal mode, traffic follows **h1 → acc1 → core1 → dc1 → srv1** in both directions, so each
failure test breaks the path the flow is actually using. ECMP mode (`scripts/ecmp.sh on`)
shares load across both cores.

## VRRP

| Router | Real IP     | Priority | Role   |
|--------|-------------|----------|--------|
| acc1   | 10.10.10.2  | 200      | Master |
| acc2   | 10.10.10.3  | 100      | Backup |

Virtual IP 10.10.10.1, VRID 10, VRRPv3, preempt on. Virtual MAC = `00:00:5e:00:01:0a`
(RFC 5798: `00-00-5E-00-01-{VRID}`).
