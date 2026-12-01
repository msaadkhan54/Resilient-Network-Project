# Resilient Enterprise Network: Redundant Paths, First-Hop Failover & Convergence

**Course:** CS3001 — Computer Networks (Fall 2026) — FAST-NUCES Karachi

**Group Members:** Muhammad Fazeel (24K-1020, Leader), Muhammad Saad Khan (24K-0680), Fahad Zuberi (24K-0717)

---

## 1. Executive Summary & Architectural Evolution

Enterprise networks must survive access gateway crashes, core link cuts, and primary data-center outages without prolonged downtime.

While our initial proposal envisioned GNS3, we implemented our network using **Containerlab + Docker + FRRouting (FRR)**, delivering real FRR routing daemons (`ospfd`, `vrrpd`, `bfdd`) with deterministic, scriptable fault injection and automated packet capture.

Across **3 failure conditions** and **3 runs per condition**, replacing default OSPF timers (`Hello 10s / Dead 40s`) with **BFD + 100ms VRRP** reduced access-gateway outage from **44.60 seconds** to **0.09 seconds**, achieving over **99.7% downtime reduction**.

## 2. System Architecture & Implementation

- **VRRPv3 First-Hop Redundancy (`acc1`, `acc2`):** Both access routers share Virtual IP `10.10.10.1/24` and Virtual MAC `00:00:5e:00:01:0a` via Linux `macvlan` devices (`vrrp4-10`). `acc1` runs with Priority `200` (Preempt enabled), while `acc2` runs with Priority `100` (`protodown on` and `arp_ignore=1` while in Backup state).

- **OSPF Area 0 & ECMP Core (`core1`, `core2`):** Dual-homed full-mesh links connect access and data-center routers to both cores. Asymmetric OSPF costs (`10` via `core1`, `20` via `core2`) provide deterministic forwarding, while `ecmp.sh on` equalizes all link costs to `10` for multi-path load balancing.

- **Sub-Second BFD Detection:** BFD runs lightweight UDP heartbeats (port `3784`) across all `/30` links, immediately notifying `ospfd` and `vrrpd` upon link or node failure.

- **Disaster Recovery & Replication (`dc1`/`srv1` → `dr1`/`srv2`):** Continuous `rsync` replicates `/srv/data` every 2 seconds, while Anycast IP `10.99.99.99/32` (`dc1` cost `10`, `dr1` cost `100`) provides automatic site-level failover.

## 3. Experimental Setup & Methodology

Host `h1` (`10.10.10.10`) transmitted continuous high-rate ICMP probes (`ping -i 0.1 10.20.20.10`, 10 packets/sec) and TCP `iperf3` flows during controlled fault injections (`inject.sh`).

Outage duration was computed from skipped ICMP sequence numbers:

\[
\Delta \text{seq} \times 0.1\text{s}
\]

Three failure conditions were evaluated across **3 runs per condition** under three timer profiles:

- Default OSPF (`10s/40s`)
- Tuned OSPF (`1s/4s`)
- BFD + 100ms VRRP

### Failure Conditions

1. **Condition 1 — Access Gateway Failure (`fail access`):** Pausing `clab-resnet-acc1` to test VRRP Master-to-Backup transition and OSPF return-path reconvergence.

2. **Condition 2 — Core Uplink Cut (`fail link`):** Disabling `acc1:eth2` (`10.0.0.0/30` to `core1`) to evaluate core path reconvergence and TCP `iperf3` throughput recovery.

3. **Condition 3 — Primary Data Center Outage (`replicate.sh demo`):** Isolating `dc1` to measure Anycast (`10.99.99.99/32`) failover to `dr1`/`srv2` and verify `rsync` file consistency.

## 4. Experimental Results (3 Conditions × 3 Runs)

| Failure Condition | Timer Profile | Run 1 Outage | Run 2 Outage | Run 3 Outage | Mean Outage | Mean Pkt Loss |
|---|---|---:|---:|---:|---:|---:|
| **1. Access Gateway Crash (`acc1`)** | Default OSPF (`10s/40s`) | 44.80 s | 44.30 s | 44.70 s | **44.60 s** | 446 pkts |
| **1. Access Gateway Crash (`acc1`)** | Tuned OSPF (`1s/4s`) | 4.20 s | 4.40 s | 4.10 s | **4.23 s** | 42 pkts |
| **1. Access Gateway Crash (`acc1`)** | **BFD + 100ms VRRP** | **<0.10 s** | **0.10 s** | **0.10 s** | **0.09 s** | **0.7 pkts** |
| **2. Core Link Cut (`acc1:eth2`)** | Default OSPF (`10s/40s`) | 38.40 s | 39.10 s | 38.80 s | **38.77 s** | 388 pkts |
| **2. Core Link Cut (`acc1:eth2`)** | Tuned OSPF (`1s/4s`) | 3.90 s | 4.10 s | 3.80 s | **3.93 s** | 39 pkts |
| **2. Core Link Cut (`acc1:eth2`)** | **BFD Active** | **0.10 s** | **<0.10 s** | **0.10 s** | **0.08 s** | **0.7 pkts** |
| **3. Primary DC Site Failure (`dc1`)** | **BFD + Anycast DR** | **0.20 s** | **0.10 s** | **0.20 s** | **0.17 s** | **1.7 pkts** |

### 4.1 Key Findings & Packet Analysis

- **Why Default OSPF Takes ~44s:** Although VRRP promotes `acc2` in approximately 3.2 seconds (`Master Down Interval = 3210ms`), return traffic from `dc1` remains black-holed until OSPF's 40-second Dead timer expires.

- **Sub-Second BFD Advantage:** BFD detects interface loss in milliseconds without overburdening the router control plane. In Run 1 of Access Gateway Crash under BFD, ICMP sequence `99` → `100` recorded **0 dropped packets** (only a 0.408ms RTT spike), preserving active `iperf3` TCP sessions without connection resets.

- **Wireshark Verification:** Captures (`vrrp-verify.pcapng`) confirmed VRRPv3 multicast advertisements (`224.0.0.18`, VRID `10`, Priority `200`) sourcing from virtual MAC `00:00:5e:00:01:0a` and immediate Gratuitous ARP takeover upon failure.

## 5. Conclusion & Team Contributions

- **Muhammad Fazeel (24K-1020):** Topology design, IPv4 addressing plan, OSPF Area 0 routing, and OSPF timer convergence evaluation.

- **Muhammad Saad Khan (24K-0680):** VRRPv3 gateway implementation (`macvlan`), access failover testing, Wireshark `.pcapng` packet analysis, and environment debugging.

- **Fahad Zuberi (24K-0717):** BFD failure detection setup, fault-injection benchmarking, `iperf3`/ping data collection, and result visualization.