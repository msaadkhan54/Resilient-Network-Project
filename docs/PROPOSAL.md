# Project Proposal

## 1. Project Title and Group

**Title:** Resilient Enterprise Network: Redundant Paths, First-Hop Failover and Convergence

| Group No. | Member | Name | Student ID |
|-----------|--------|------|------------|
| ______ | Member 1 | ____________________ | __________ |
| ______ | Member 2 | ____________________ | __________ |

---

## 2. Proposed Project Description

### 2.1 Problem

Business continuity depends on how fast a network routes around a failure. An enterprise can
buy redundant routers and links, but if the protocols take 40 seconds to notice that a device
has died, users still lose their sessions, calls drop and transactions time out. The
redundancy only helps as much as the **failure-detection settings** allow. This project builds
a fully redundant enterprise network, breaks it on purpose, and measures how long users are
actually cut off under different detection settings.

### 2.2 How the system works

The network is emulated with **containerlab** using **FRRouting (FRR)** routers and Linux
hosts, all built from free and open-source software. It has four layers:

1. **User LAN (10.10.10.0/24).** A user host (h1) sits behind a Layer-2 switch together with
   two access routers, acc1 and acc2. The host's default gateway is not a real router but a
   **VRRP virtual gateway** (10.10.10.1, VRID 10). acc1 is the VRRP Master (priority 200) and
   answers for the virtual IP with the virtual MAC `00:00:5e:00:01:0a`. acc2 is the Backup
   (priority 100) and takes over when acc1's advertisements stop.
2. **Dual-homed OSPF core.** Each access router connects to both core routers (core1, core2),
   and the cores are linked to each other. All router links run **OSPFv2 in area 0**. Link
   costs are planned so that traffic normally follows one deterministic primary path
   (acc1 → core1 → dc1). An optional **ECMP** mode makes all costs equal so traffic is shared
   across both cores.
3. **Two sites.** A **primary data centre** (dc1 + server srv1, 10.20.20.0/24) and a
   **disaster-recovery (DR) site** (dr1 + server srv2, 10.30.30.0/24) are each dual-homed to
   both cores. Both servers also hold an **anycast service address** (10.99.99.99). The DC
   advertises it with a better OSPF metric, so users reach the DC normally and the DR site
   automatically when the DC disappears.
4. **Measurement plane.** From the user host we run a continuous high-rate ping
   (`ping -D -O -i 0.01`: one timestamped probe every 10 ms) and an **iperf3** TCP flow
   (0.1 s reporting intervals). While they run, **tcpdump** records VRRP advertisements, every
   router logs kernel route changes with microsecond timestamps (`ip -ts monitor route`), and
   FRR logs OSPF adjacency and BFD state changes. All containers share one kernel clock, so
   these timestamps can be compared directly.

A test script injects a failure at a recorded instant, observes the network, collects all
data, restores the failure and computes the metrics automatically. Three failures are tested:

* **(a) Access router failure:** the VRRP Master (acc1) dies.
* **(b) Core link failure:** the acc1–core1 link on the primary path fails.
* **(c) Whole primary site failure:** the DC router and server disappear; service must move
  to the DR site through anycast.

Each failure can be **silent** (the device freezes or the link silently drops everything while
interfaces stay up, as with a hung router or a dead provider circuit) or **hard** (the
interface goes down and neighbours notice at once). Silent failures are where the detection
timers decide the outage, so they are the main experiment. Hard failures give the best-case
baseline.

Every scenario is repeated under three **failure-detection profiles**:

| Profile | OSPF hello / dead | BFD | VRRP advertisement |
|---------|-------------------|-----|--------------------|
| Default | 10 s / 40 s | off | 1 s |
| Tuned | 1 s / 4 s | off | 300 ms |
| BFD | 10 s / 40 s | 100 ms × 3 (300 ms) | 100 ms |

### 2.3 Evaluation metrics

* **Failover time** = lost pings × 10 ms, plus the longest gap between replies.
* **VRRP master transition time:** from failure to acc2's first advertisement as Master (from the capture).
* **OSPF failure-detection time:** from failure to the first neighbour `Full → Down` log entry.
* **OSPF convergence time:** from failure to the last OSPF route change in any router's routing table.
* **TCP throughput dip:** baseline vs. minimum throughput, time below 10 % of baseline, and recovery time.

Results are summarised as mean ± standard deviation over repeated runs, with a timeline plot
for each run and a comparison chart across all scenarios and profiles. The expected outcome is
an outage of roughly 30–40 s with default timers, 3–4 s with tuned timers and well under one
second with BFD. Scenario (a) shows a less obvious result: the user's outage is set by the
**slower** of VRRP and OSPF, because return traffic keeps going to the dead router until OSPF
detects it.

### 2.4 Functional features

| ID | Functional feature |
|----|--------------------|
| F1 | Redundant topology and addressing plan: dual-homed access pair, two-router core, primary and DR sites, generated automatically from one addressing table |
| F2 | OSPFv2 intra-AS routing in area 0 with planned link costs, point-to-point core links and passive LANs, verified through neighbour and routing tables |
| F3 | VRRPv3 first-hop redundancy: shared virtual IP and virtual MAC, priority-based Master election, preemption, virtual MAC verified in Wireshark |
| F4 | Scripted failure injection for the access router, a core link and the whole primary site, in silent and hard modes, with automatic restoration |
| F5 | Timestamped measurement: 10 ms ICMP probing, iperf3 TCP flow, VRRP packet capture, kernel route-change monitor and FRR protocol logs |
| F6 | Switchable failure-detection profiles (default OSPF timers, tuned OSPF timers, BFD), applied to the whole network with one command |
| F7 | Automatic metric extraction and reporting: failover time, VRRP transition, OSPF detection and convergence, TCP dip, plus per-run timelines and summary charts |
| F8 | BFD for sub-second failure detection, bound to OSPF (optional advanced feature) |
| F9 | ECMP load sharing across the core (optional advanced feature) |
| F10 | Anycast service IP at both sites, so the service fails over to the DR site automatically (optional advanced feature) |
| F11 | File replication from the DC to the DR site with rsync, so the DR site serves up-to-date data after failover (optional advanced feature) |
| F12 | Configuration backup and restore of all routers with Ansible (optional advanced feature) |

---

## 3. Plan of Work (next 5 weeks)

### 3.1 Weekly schedule

| Week | Member 1: Routing & Core Resilience | Member 2: First-Hop Redundancy & Measurement | Joint milestone |
|------|-------------------------------------|----------------------------------------------|-----------------|
| 1 | Addressing plan, topology design, containerlab topology file, router images (F1) | Host/server/switch images, LAN and server setup, VRRP design (F3 design) | Lab deploys; all nodes reachable on their links |
| 2 | OSPF configuration, link-cost plan, verification of neighbours and routing tables (F2) | VRRP on acc1/acc2, virtual MAC verified in Wireshark, keepalived fallback (F3) | End-to-end ping h1 → DC through the virtual gateway |
| 3 | Core-link and site failure injection, silent/hard modes (F4: b, c); detection profiles: OSPF timers and BFD (F6, F8) | Access-router failure injection (F4: a); measurement harness: ping, iperf3, capture, route monitor (F5) | First complete measured run of each scenario |
| 4 | ECMP mode (F9); anycast service and DR failover (F10) | Metric extraction and reports, timelines, summary charts (F7); rsync replication (F11) | Full matrix: 3 profiles × 3 scenarios × 3 runs |
| 5 | Interpretation of OSPF/BFD results; detection vs. reaction analysis | Ansible backup/restore (F12); interpretation of VRRP/TCP results | Final report, demo and presentation |

### 3.2 Contribution split by functional feature

**Member 1: Routing, Core Resilience and Detection**

| Feature | Contribution |
|---------|--------------|
| F1 | Designs the redundant topology and the addressing and link-cost plan; writes the containerlab topology and the config generator |
| F2 | Configures and verifies OSPFv2 on all six routers (point-to-point links, passive LANs, deterministic primary path, SPF throttle timers) |
| F4 (b, c) | Implements core-link and whole-site failure injection (netem silent loss, interface down, node freeze) and restoration |
| F6 | Implements the switchable OSPF timer profiles (10/40 s, 1/4 s) and the convergence wait logic |
| F8 | Configures BFD profiles (100 ms × 3) and binds them to OSPF |
| F9 | Implements ECMP mode and demonstrates per-flow load sharing and partial impact of a link failure |
| F10 | Implements the anycast service address with metric-based DC preference and automatic DR takeover |

**Member 2: First-Hop Redundancy, Measurement and Operations**

| Feature | Contribution |
|---------|--------------|
| F3 | Configures VRRPv3 (virtual IP, virtual MAC macvlan, priorities, preemption, advertisement intervals); verifies the virtual MAC in Wireshark; provides the keepalived alternative |
| F4 (a) | Implements access-router failure injection (silent freeze and hard interface failure) and Master recovery |
| F5 | Builds the measurement harness: 10 ms timestamped ping, iperf3 flow, VRRP capture, kernel route monitor and FRR log collection |
| F7 | Writes the analysis that turns raw data into failover time, VRRP transition, OSPF detection/convergence and TCP dip, plus timeline and summary charts |
| F11 | Implements rsync replication from the DC to the DR site and the failover demo of the replicated service |
| F12 | Implements Ansible playbooks for configuration backup and restore of every router |

Both members run the final experiment matrix together, cross-check each other's results and
write the final report.

---

## 4. References

1. J. Moy, "OSPF Version 2," RFC 2328, IETF, April 1998.
2. S. Nadas, "Virtual Router Redundancy Protocol (VRRP) Version 3 for IPv4 and IPv6," RFC 5798, IETF, March 2010.
3. D. Katz and D. Ward, "Bidirectional Forwarding Detection (BFD)," RFC 5880, IETF, June 2010.
4. D. Katz and D. Ward, "BFD for IPv4 and IPv6 (Single Hop)," RFC 5881, IETF, June 2010.
5. D. Katz and D. Ward, "Generic Application of Bidirectional Forwarding Detection (BFD)," RFC 5882, IETF, June 2010.
6. J. Postel, "Internet Control Message Protocol," RFC 792, IETF, September 1981.
7. C. Hopps, "Analysis of an Equal-Cost Multi-Path Algorithm," RFC 2992, IETF, November 2000.
8. J. Abley and K. Lindqvist, "Operation of Anycast Services," RFC 4786, IETF, December 2006.
9. P. Francois, C. Filsfils, J. Evans and O. Bonaventure, "Achieving sub-second IGP convergence in large IP networks," *ACM SIGCOMM Computer Communication Review*, vol. 35, no. 3, pp. 35–44, 2005.
10. J. F. Kurose and K. W. Ross, *Computer Networking: A Top-Down Approach*, 8th ed., Pearson, 2021 (Ch. 5: intra-AS routing, OSPF).
11. FRRouting Project, "FRR User Guide: OSPFv2, VRRP, BFD," https://docs.frrouting.org/
12. containerlab, "containerlab documentation," https://containerlab.dev/
13. ESnet, "iperf3 documentation," https://software.es.net/iperf/
14. keepalived, "Keepalived User Guide," https://keepalived.readthedocs.io/
15. Wireshark Foundation, "Wireshark User's Guide," https://www.wireshark.org/docs/
16. rsync project, "rsync documentation," https://rsync.samba.org/documentation.html
17. Red Hat, "Ansible Documentation," https://docs.ansible.com/
