# Architecture Diagram & IPv4 Addressing Plan

**Course:** CS3001 — Computer Networks (Fall 2026) — FAST-NUCES Karachi

**Group Members:** Muhammad Fazeel (24K-1020), Muhammad Saad Khan (24K-0680), Fahad Zuberi (24K-0717)

---

## 1. Network Topology Diagram

```text
                       +-------------------+
                       |   Client Host     |
                       |   h1 (10.10.10.10)|
                       +---------+---------+
                                 | eth1
                       +---------+---------+
                       |   L2 Access SW    |
                       |        sw         |
                       +----+---------+----+
                       eth2 |         | eth3
             +--------------+         +--------------+
             | eth1 (VIP: 10.10.10.1/24)             | eth1
   +---------+---------+                   +---------+---------+
   |   Access Router 1 |                   |   Access Router 2 |
   | acc1 (10.10.10.2) |                   | acc2 (10.10.10.3) |
   | VRRP Master (200) |                   | VRRP Backup (100) |
   +----+---------+----+                   +----+---------+----+
   eth2 |         | eth3                   eth2 |         | eth3
        |         +--------------+   +----------+         |
        |                        |   |                    |
   +----+--------------+         |   |         +----------+--------+
   |   Core Router 1   |         |   |         |   Core Router 2   |
   |  core1 (10.255.0.11)  +-----+   +-----+   |  core2 (10.255.0.12)  |
   +----+----+----+----+         eth5          +----+----+----+----+
   eth3 |    |    | eth4  <----------------->  eth3 |    |    | eth4
        |    |    +--------------+   +--------------+    |    |
        |    +--------------+    |   |    +--------------+    |
   +----+--------------+    |    |   |    |    +--------------+----+
   | Primary DC Router |    |    |   |    |    |  DR Site Router   |
   |  dc1 (10.255.0.21)     +----+   +----+    |  dr1 (10.255.0.31)     |
   +---------+---------+                       +---------+---------+
             | eth3                                      | eth3
   +---------+---------+                       +---------+---------+
   | Primary App Server|  === rsync (2s) ===>  |  DR App Server    |
   | srv1 (10.20.20.10)|                       | srv2 (10.30.30.10)|
   +-------------------+                       +-------------------+
```

## 2. Device Inventory & Loopbacks

| Device | Container | Role | Loopback / Router ID |
|---|---|---|---|
| h1 | `clab-resnet-h1` | Client Host (`10.10.10.10/24`, GW `10.10.10.1`) | N/A |
| sw | `clab-resnet-sw` | Layer-2 Access Switch | N/A |
| acc1 | `clab-resnet-acc1` | Access Router 1 (VRRP Master, Priority 200, Preempt) | `10.255.0.1/32` |
| acc2 | `clab-resnet-acc2` | Access Router 2 (VRRP Backup, Priority 100) | `10.255.0.2/32` |
| core1 | `clab-resnet-core1` | Primary Core Router (OSPF Area 0) | `10.255.0.11/32` |
| core2 | `clab-resnet-core2` | Secondary Core Router (OSPF Area 0) | `10.255.0.12/32` |
| dc1 | `clab-resnet-dc1` | Primary Data Center Edge Router | `10.255.0.21/32` |
| dr1 | `clab-resnet-dr1` | Disaster Recovery Site Edge Router | `10.255.0.31/32` |
| srv1 | `clab-resnet-srv1` | Primary Web/Data Server (`10.20.20.10/24`) | Anycast `10.99.99.99/32` |
| srv2 | `clab-resnet-srv2` | DR Web/Data Server (`10.30.30.10/24`) | Anycast `10.99.99.99/32` |

## 3. Subnet & Point-to-Point Addressing Plan

| Network Segment | Subnet | Endpoint A (Port / IP) | Endpoint B (Port / IP) | Default OSPF Cost |
|---|---|---|---|---|
| User LAN | `10.10.10.0/24` | h1:eth1 (`10.10.10.10`) | acc1:eth1 (`10.10.10.2`) / acc2:eth1 (`10.10.10.3`) | 10 |
| VRRP Virtual Gateway | `10.10.10.0/24` | acc1:vrrp4-10 (`10.10.10.1`) | acc2:vrrp4-10 (`10.10.10.1`) | Virtual MAC: `00:00:5e:00:01:0a` |
| acc1 ↔ core1 | `10.0.0.0/30` | acc1:eth2 (`10.0.0.1`) | core1:eth1 (`10.0.0.2`) | 10 |
| acc1 ↔ core2 | `10.0.0.4/30` | acc1:eth3 (`10.0.0.5`) | core2:eth1 (`10.0.0.6`) | 20 |
| acc2 ↔ core1 | `10.0.0.8/30` | acc2:eth2 (`10.0.0.9`) | core1:eth2 (`10.0.0.10`) | 10 |
| acc2 ↔ core2 | `10.0.0.12/30` | acc2:eth3 (`10.0.0.13`) | core2:eth2 (`10.0.0.14`) | 20 |
| core1 ↔ core2 | `10.0.0.16/30` | core1:eth5 (`10.0.0.17`) | core2:eth5 (`10.0.0.18`) | 10 |
| core1 ↔ dc1 | `10.0.0.20/30` | core1:eth3 (`10.0.0.21`) | dc1:eth1 (`10.0.0.22`) | 10 |
| core2 ↔ dc1 | `10.0.0.24/30` | core2:eth3 (`10.0.0.25`) | dc1:eth2 (`10.0.0.26`) | 20 |
| core1 ↔ dr1 | `10.0.0.28/30` | core1:eth4 (`10.0.0.29`) | dr1:eth1 (`10.0.0.30`) | 10 |
| core2 ↔ dr1 | `10.0.0.32/30` | core2:eth4 (`10.0.0.33`) | dr1:eth2 (`10.0.0.34`) | 20 |
| Primary DC LAN | `10.20.20.0/24` | dc1:eth3 (`10.20.20.1`) | srv1:eth1 (`10.20.20.10`) | 10 |
| DR Site LAN | `10.30.30.0/24` | dr1:eth3 (`10.30.30.1`) | srv2:eth1 (`10.30.30.10`) | 10 |
| Out-of-Band Mgmt | `172.20.20.0/24` | Docker Bridge `resnet-mgmt` | All containers (eth0) | N/A |

## 4. Communication & Control-Plane Flows

### 4.1 Normal Client Traffic (h1 → srv1)

- h1 forwards packets to its default gateway `10.10.10.1` (`00:00:5e:00:01:0a`).
- acc1 routes traffic through the lowest-cost OSPF path:

  `acc1:eth2 → core1:eth3 → dc1:eth3 → srv1`

### 4.2 VRRPv3 First-Hop Failover

- acc1 sends VRRP advertisements to multicast address `224.0.0.18` using IP Protocol 112.
- When acc1 fails, acc2 assumes Master status.
- acc2 sends a Gratuitous ARP to update the switch's MAC table without requiring any changes to h1's gateway configuration.

### 4.3 OSPF & BFD Control Plane

- Routers exchange OSPF Link-State Advertisements (LSAs) using multicast address `224.0.0.5` (IP Protocol 89) in Area 0.
- BFD uses UDP probes on port `3784` for sub-second link and node failure detection.

### 4.4 DR Replication & Anycast Failover

- `srv1:/srv/data` continuously replicates data to `srv2:/srv/data` using `rsync` every 2 seconds.
- Both dc1 (metric 10) and dr1 (metric 100) advertise the Anycast IP `10.99.99.99/32`.
- If dc1 fails, OSPF reroutes Anycast requests to dr1/srv2.