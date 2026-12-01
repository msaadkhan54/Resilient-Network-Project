# Demo & Explanation Guide

This guide covers what the project does, the concepts you need to explain it, how to prepare
your laptop, a minute-by-minute demo script, every feature in detail, and answers to the
questions an instructor is likely to ask.

---

## Part 1 — The project in one minute

> "Companies buy two of everything (two routers, two links, two data centres) so the network
> keeps working when something breaks. But having a backup is not enough: the network first has
> to **notice** that something broke, and that is controlled by protocol **timers**. We built a
> fully redundant enterprise network out of open-source routers, broke it on purpose in three
> ways, and measured **how many milliseconds users were cut off** with default timers, tuned
> timers and BFD. With default settings users lose about 30–40 seconds; with BFD it drops to
> well under one second."

Three things to remember:

1. **Redundancy**: two gateways (VRRP), two core routers, two paths, two sites.
2. **Detection decides the outage**: OSPF hello/dead timers, VRRP advertisements, BFD.
3. **We measure it, we don't guess**: a ping every 10 ms means each lost ping = 10 ms of outage.

---

## Part 2 — The network, explained piece by piece

```
                 h1  10.10.10.100   (the "user" PC)
                  |
                 sw  (Layer-2 switch)
               /    \
           acc1      acc2          share virtual gateway 10.10.10.1 (VRRP)
           |   \    /   |
           |    \  /    |          every access router connects to BOTH cores
           |    /  \    |
          core1 ---- core2         OSPF core
           |   \    /   |
           |    \  /    |
           |    /  \    |
          dc1        dr1
           |          |
          srv1       srv2          anycast service 10.99.99.99 on both
       Primary DC   DR site
```

| Device | Role | What it runs |
|--------|------|--------------|
| h1 | the user's PC; runs the ping and iperf3 tests | Alpine Linux |
| sw | an ordinary Layer-2 switch for the user LAN | Linux bridge |
| acc1, acc2 | access routers / default gateways for the LAN | FRR: OSPF + VRRP + BFD |
| core1, core2 | core routers; everything passes through them | FRR: OSPF + BFD |
| dc1 | router of the primary data centre | FRR: OSPF + BFD |
| dr1 | router of the disaster-recovery site | FRR: OSPF + BFD |
| srv1, srv2 | servers: iperf3 server, small web server, rsync | Alpine Linux |

**Normal traffic path:** h1 → (VRRP gateway = acc1) → core1 → dc1 → srv1, and the same path back.
We chose OSPF link costs (see `docs/addressing-plan.md`) so this path is predictable. When we
break something, we know exactly which path the test traffic was using.

---

## Part 3 — Concepts you must be able to explain

### 3.1 Default gateway and why it is a single point of failure
A PC has exactly **one** default gateway IP configured. If that router dies, the PC can't
reach anything outside its subnet, even if a second router sits on the same LAN. The PC
doesn't know about the second router.

### 3.2 VRRP (Virtual Router Redundancy Protocol, RFC 5798)
- Two routers pretend to be **one virtual router** with a **virtual IP** (10.10.10.1) and a
  **virtual MAC** (`00:00:5e:00:01:0a`, where the last byte `0a` = VRID 10).
- The PC uses 10.10.10.1 as its gateway and never knows which real router answers.
- The router with the **highest priority** is the **Master** (acc1 = 200); the other is the
  **Backup** (acc2 = 100).
- The Master sends **advertisements** to multicast 224.0.0.18 (IP protocol 112) every
  *advertisement interval* (1 s by default).
- If the Backup hears nothing for the **Master_Down_Interval** it takes over:
  `Master_Down = 3 × Adv_Interval + Skew`, where `Skew = (256 − priority) / 256 × Adv_Interval`.
  For acc2: 3 × 1 s + 0.61 s = **3.61 s**.
- When it takes over, the new Master sends a **gratuitous ARP** so the switch learns that the
  virtual MAC now lives on a different port. The PC's ARP table doesn't change at all, because
  the MAC is the same.
- **Preemption**: when acc1 comes back with the higher priority, it takes the Master role back.

### 3.3 OSPF (Open Shortest Path First, OSPFv2, RFC 2328)
- A **link-state** interior routing protocol (intra-AS). Every router learns the full map of
  the network (the link-state database) and runs **Dijkstra's SPF algorithm** to find the
  lowest-**cost** paths.
- Neighbours find each other with **Hello** packets (multicast 224.0.0.5, IP protocol 89).
- **Hello interval** = how often hellos are sent (default 10 s).
  **Dead interval** = how long without hellos before the neighbour is declared dead
  (default 40 s = 4 × hello).
- Neighbour states: Down → Init → 2-Way → ExStart → Exchange → Loading → **Full**.
- When a neighbour dies, the router floods an updated **LSA** (link-state advertisement), every
  router reruns SPF and updates its routing table. This is **convergence**.
- We use **point-to-point** network type on router links, which skips the DR/BDR election and
  brings adjacencies up faster.
- LANs facing hosts are **passive**: the subnet is advertised, but no hellos are sent there.

### 3.4 Convergence = detection + reaction
```
 failure ──► DETECTION ──────────────────► REACTION ──────► traffic flows again
            (dead timer / BFD / VRRP         (LSA flooding, SPF run,
             master-down timer)               routing-table update, GARP)
            seconds ... milliseconds          ~10–100 ms
```
Detection is almost always the bigger part. That's why the project changes **detection
settings** and measures the result.

### 3.5 BFD (Bidirectional Forwarding Detection, RFC 5880/5881)
- A very lightweight "are you alive?" protocol between two neighbours (UDP port 3784).
- We send BFD packets every **100 ms**, and if **3** in a row are missed (multiplier 3), the
  neighbour is declared down after **≈ 300 ms**.
- BFD doesn't route anything itself. It **tells OSPF** "this neighbour is gone", and OSPF
  reacts at once instead of waiting 40 s.
- Why not just set OSPF hellos to 100 ms? OSPF hellos are processed by the routing daemon and
  are heavier. BFD is built for fast, cheap detection, and one BFD session can serve several
  protocols.

### 3.6 Silent vs. hard failure (important; instructors like this point)
- **Hard failure**: the cable is pulled, so the neighbour's interface goes *down* and it knows
  instantly. Timers don't matter.
- **Silent failure**: the router hangs, or a link behind a switch or provider dies, but the
  interface stays *up*. The neighbour only finds out when hellos stop arriving. **Timers matter.**
- Our scripts can do both. Silent failure is the main experiment because it's the realistic,
  dangerous case.

### 3.7 ECMP (Equal-Cost Multi-Path)
When two paths have the same OSPF cost, the router installs both and load-shares traffic. Each
flow is hashed onto one path, so packets of the same flow stay in order.

### 3.8 Anycast
The **same IP address** (10.99.99.99) is placed on servers at both sites. OSPF carries both
routes; the DC's has the lower metric (10 vs. 100), so everyone goes to the DC. If the DC
disappears, its route is withdrawn and traffic **automatically** goes to the DR site, without
any DNS change or client reconfiguration.

### 3.9 ICMP, ping and iperf3
- `ping -D -O -i 0.01`: one ICMP echo every **10 ms** (100 per second). `-D` prints a precise
  timestamp on every line; `-O` prints "no answer yet" for every lost reply. So
  **lost pings × 10 ms = outage time**, at 10 ms resolution.
- **iperf3**: sends a continuous TCP stream and reports throughput every 0.1 s, which shows how
  a real application (file transfer) suffers and recovers.

---

## Part 4 — Tools and technologies (what each is, and why we used it)

| Tool | What it is | Why we used it |
|------|-----------|----------------|
| **containerlab** | Builds virtual network labs from a YAML file using containers | Whole topology in one file, deploys in about a minute, free, reproducible |
| **Docker** | Runs lightweight containers | Each router and host is a container |
| **FRRouting (FRR)** | Open-source routing suite (used in real products) | Provides OSPF, VRRP, BFD with a Cisco-like CLI (`vtysh`) |
| **keepalived** | Another VRRP implementation | Backup option if FRR's VRRP has kernel issues |
| **iputils ping** | ICMP test tool | 10 ms probing with timestamps |
| **iperf3** | TCP throughput tester | Measures the throughput dip |
| **tcpdump / Wireshark** | Packet capture / analysis | Proves the virtual MAC, timestamps VRRP takeover |
| **tc netem** | Linux traffic control, can drop packets | Creates *silent* failures (100 % loss) |
| **ip monitor** | Prints kernel routing-table changes live | Exact time each route changed = convergence time |
| **Python** | Analysis scripts | Turns raw logs into metrics, tables and graphs |
| **rsync** | File synchronisation | Copies data from DC to DR |
| **Ansible** | Automation tool | Backs up and restores every router's configuration |

**GNS3 vs. containerlab:** the project brief allows either. We chose containerlab because it's
lighter (containers, not VMs), the topology is text you can version-control, and everything
can be scripted for repeatable measurements.

---

## Part 5 — What to install for the demo

**Laptop requirements:** Windows 10/11, 8 GB RAM (16 GB is more comfortable), about 10 GB free
disk, virtualization enabled in BIOS.

| # | Install | How |
|---|---------|-----|
| 1 | WSL2 + Ubuntu 24.04 | PowerShell as Administrator: `wsl --install -d Ubuntu-24.04`, restart, create a user |
| 2 | Docker Engine (inside Ubuntu) | `curl -fsSL https://get.docker.com \| sudo sh` then `sudo usermod -aG docker $USER`, reopen Ubuntu |
| 3 | containerlab | `bash -c "$(curl -sL https://get.containerlab.dev)"` |
| 4 | Python + graphs + Ansible | `sudo apt install -y python3 python3-matplotlib ansible` and `ansible-galaxy collection install community.docker` |
| 5 | Wireshark (on Windows) | Download from wireshark.org |
| 6 | Windows Terminal (usually pre-installed) | Lets you open several Ubuntu tabs side by side |

Do **not** also install Docker Desktop.

### The day before the demo (important)
1. Copy the project into Ubuntu: `cp -r /mnt/c/<path>/resilient-network ~/` and `cd ~/resilient-network`.
2. `chmod +x scripts/*.sh node-scripts/*.sh`
3. `sudo ./scripts/deploy.sh`. The first run **downloads images from the internet** (several
   minutes), so do it at home, not in class.
4. `sudo ./scripts/run-all.sh 3 silent` (about 25 min). This creates your **results**: tables,
   graphs, captures. You'll show these in the demo instead of waiting 25 minutes in class.
5. Open `results/failover.png` and one `timeline.png` to check they look right.
6. Copy `results/` to Windows so you can show the pictures even if something fails:
   `cp -r results /mnt/c/Users/<you>/Desktop/`

### On demo day
- If the lab is already running, nothing to do. If not: `sudo ./scripts/deploy.sh` (about 1–2 min, no internet needed now).
- Open **3 Ubuntu tabs** in Windows Terminal:
  - **Tab A**, "the user": continuous ping (see the demo script).
  - **Tab B**, "the operator": commands to break and inspect things.
  - **Tab C**, "the routers": `vtysh` on a router.
- Have Wireshark open with `results/verify/vrrp-verify.pcap`.

---

## Part 6 — Demo script (about 15 minutes)

Commands assume you are in `~/resilient-network`. In each step, **SAY** is what you tell the
instructor and **SHOW** is what you do.

### Step 1 — The design (1 min)
**SHOW:** the diagram in `docs/addressing-plan.md`, then `resnet.clab.yml`.
**SAY:** "12 devices, 14 links. The whole network is defined in this one file. Every access
router connects to both cores, and both sites connect to both cores, so there's no single
point of failure between the user and the data centre."

### Step 2 — Prove OSPF works (2 min)
```bash
docker exec clab-resnet-core1 vtysh -c "show ip ospf neighbor"
```
**SAY:** "core1 has 5 neighbours, all in state **Full**: both access routers, the other core and
both sites."
```bash
docker exec clab-resnet-acc1 vtysh -c "show ip route ospf"
```
**SAY:** "acc1 learned the DC subnet 10.20.20.0/24, the DR subnet and the anycast /32 through
OSPF. The `O` code means OSPF; the number in brackets [110/cost] is administrative distance
and cost."
```bash
docker exec clab-resnet-h1 traceroute -n 10.20.20.10
```
**SAY:** "The path is acc1 → core1 → dc1 → server, exactly what our cost plan intended."

### Step 3 — Prove VRRP works (2 min)
```bash
docker exec clab-resnet-acc1 vtysh -c "show vrrp"
```
**SAY:** "acc1 is **Master** with priority 200; the virtual IP is 10.10.10.1."
```bash
docker exec clab-resnet-h1 ip neigh show 10.10.10.1
```
**SAY:** "The PC's gateway MAC is `00:00:5e:00:01:0a`, the VRRP **virtual MAC**, not a real
router's MAC. That's why the PC doesn't notice when the backup takes over."
**SHOW Wireshark** (`vrrp-verify.pcap`, filter `vrrp`): source MAC `00:00:5e:00:01:0a`,
destination 224.0.0.18, VRID 10, priority 200, interval 100 cs (= 1 s).

### Step 4 — Live failover you can watch (3 min, the highlight)
**Tab A (the user):** start a visible ping, 10 per second:
```bash
docker exec -it clab-resnet-h1 ping -O -i 0.1 10.20.20.10
```
**Tab B:** switch to fast detection first, so the audience doesn't wait 40 s:
```bash
sudo ./scripts/set-profile.sh bfd
```
Then kill the gateway router:
```bash
sudo ./scripts/inject.sh fail access silent
```
**SAY while pointing at Tab A:** "I just killed acc1, the active gateway. Its interfaces are
still up but it's dead, like a crashed router. Watch the 'no answer yet' lines: only a few
pings lost, about 300–400 ms."
```bash
docker exec clab-resnet-acc2 vtysh -c "show vrrp"
```
**SAY:** "acc2 is now Master. BFD told core1 within 300 ms that acc1 is gone, so return traffic
also moved to acc2."
Bring it back:
```bash
sudo ./scripts/inject.sh restore access silent
```
**SAY:** "acc1 comes back and **preempts** the Master role because of its higher priority."

*Optional contrast (if time allows):* `sudo ./scripts/set-profile.sh default`, repeat the
failure, and let them watch 30+ seconds of "no answer yet". That makes the point very clearly.

### Step 5 — An automated measured test (2 min)
```bash
sudo ./scripts/run-test.sh link silent
```
(about 35 s with the bfd profile). **SAY:** "This runs the official test: 10 s of normal traffic,
then it cuts the acc1–core1 link silently and records everything: 10 ms pings, the TCP flow,
VRRP packets, every route change on every router. Then it repairs the link and computes the
metrics." Point at the printed `failover_time_ms`, `ospf_detect_ms`, `ospf_convergence_ms` and
`tput_dip_pct`.

### Step 6 — Site failure and anycast/DR (2 min)
```bash
sudo ./scripts/replicate.sh demo
```
**SAY:** "The DC copies its files to the DR site with rsync. The user opens the service at
10.99.99.99 and the **Primary DC** answers. Now we kill the whole DC… the same IP is now
answered by the **DR site**, and the replicated files are there. No configuration change on
the user side; OSPF moved the traffic."

### Step 7 — Results (3 min)
**SHOW:** `results/summary.md`, `results/failover.png` and one `timeline.png`.
**SAY:**
- "Default timers: about 30–40 s outage. Tuned 1 s/4 s: about 3–4 s. BFD: about 0.3–0.5 s.
  That's roughly a **100× improvement** from changing detection settings alone, with the same
  hardware."
- "In the timeline, the red line is the moment of failure, the purple line is when VRRP
  switched, and the dotted lines are when OSPF detected and converged. The ping gap and the TCP
  throughput drop to zero line up with them."
- "Interesting finding: when the gateway router dies, VRRP switches in 3.6 s, but users still
  lose 30–40 s with default timers. The **return** traffic from the DC keeps going to the dead
  router until OSPF detects it. So the outage equals the **slower** of the two protocols."

### Step 8 — Extras (if asked)
```bash
sudo ./scripts/ecmp.sh on                                           # ECMP: two equal paths
cd ansible && ansible-playbook -i inventory.yml backup.yml; cd ..   # config backup
ls backups/
```

Always return to normal at the end: `sudo ./scripts/set-profile.sh default` and `sudo ./scripts/ecmp.sh off`.

---

## Part 7 — Every feature in detail

### F1 — Redundant topology and addressing plan
- **What:** 12 nodes, 14 links. The access pair is dual-homed to two cores; both sites are
  dual-homed. Point-to-point links use /30 subnets from 10.0.0.0/24; LANs use /24s; router IDs
  come from loopbacks 10.255.0.x.
- **Files:** `resnet.clab.yml`, `docs/addressing-plan.md`, `tools/gen_configs.py`.
- **How it works:** `gen_configs.py` holds the addressing table and generates every router's
  `frr.conf`, so addresses can't get out of sync between files.

### F2 — OSPF routing
- **What:** OSPFv2, single area 0, point-to-point core links, passive LANs, planned costs:
  10 for primary links, 20 for secondary, 30 for acc2's links.
- **Why the costs:** so normal traffic takes one known path. A test that breaks "the link in
  use" therefore really breaks the path in use.
- **Show it:** `show ip ospf neighbor`, `show ip route ospf`, `show ip ospf interface eth1`
  (displays hello/dead timers and cost).

### F3 — VRRP first-hop redundancy
- **What:** VRRPv3, VRID 10, virtual IP 10.10.10.1, priorities 200/100, preemption on.
- **How it works in Linux:** FRR's `vrrpd` needs a **macvlan** interface (`vrrp4-10`) that
  carries the virtual MAC and virtual IP. `node-scripts/vrrp-macvlan.sh` creates it. On the
  Backup, FRR keeps that interface "protodown" so it doesn't answer for the virtual IP.
- **sysctls (`router-init.sh`):** `arp_ignore=1` and `arp_announce=2` stop the real interface
  from answering ARP for the virtual IP; `rp_filter=0` stops Linux dropping packets that arrive
  on an unexpected path during failover.
- **Fallback:** `scripts/vrrp-impl.sh keepalived` switches to keepalived if your kernel has
  trouble with FRR's macvlan approach.

### F4 — Failure injection (`scripts/inject.sh`)
| Scenario | Silent version | Hard version |
|----------|---------------|--------------|
| (a) access router acc1 | all its interfaces drop 100 % of outgoing packets (`tc netem`), then the container is frozen (`docker pause`) | all its interfaces set down |
| (b) core link acc1–core1 | both ends drop 100 % (`tc netem`) | one end set down |
| (c) whole primary site | dc1 and srv1 black-holed and frozen | dc1's core links set down |

**Why both netem and pause for a dead router?** `docker pause` alone only freezes the
programs. The Linux kernel inside the container would keep forwarding packets and answering
ping and ARP, so it wouldn't be a dead router. Dropping all outgoing packets kills the data
plane; pausing kills the control plane (no more OSPF, VRRP or BFD packets).

**Why never `docker stop`?** containerlab's virtual cables (veth pairs) are deleted when a
container stops and don't come back on restart.

### F5 — Measurement (`scripts/run-test.sh`)
During every test, all of this runs at the same time:
1. `ping -D -O -i 0.01` from h1, one probe every 10 ms with timestamps.
2. `iperf3 -c <server> -i 0.1 -b 200M`, a TCP flow reporting every 0.1 s.
3. `tcpdump` on h1 capturing VRRP and ARP (`vrrp.pcap`).
4. `ip -ts monitor route` on every router, logging every routing-table change with microsecond timestamps.
5. FRR logs with microsecond timestamps, recording OSPF adjacency changes ("Full -> Deleted").

**Why are the timestamps comparable?** All containers share the same Linux kernel, and
therefore the same clock.

### F6 — Detection profiles (`scripts/set-profile.sh`)
| Profile | OSPF hello/dead | BFD | VRRP advert | Expected detection |
|---------|-----------------|-----|-------------|--------------------|
| default | 10 s / 40 s | off | 1 s | OSPF 30–40 s, VRRP 3.6 s |
| tuned | 1 s / 4 s | off | 300 ms | OSPF 3–4 s, VRRP ≈1.1 s |
| bfd | 10 s / 40 s | 100 ms × 3 | 100 ms | ≈0.3 s for both |

The script changes every router, then waits until all adjacencies are Full again. During the
change the two ends briefly have different timers, which OSPF doesn't allow, so adjacencies bounce.

**Why 30–40 s and not exactly 40 s?** The dead timer restarts at each received hello. If the
failure happens 9 s after the last hello, only 31 s remain.

### F7 — Analysis (`analysis/analyze.py`, `analysis/summarize.py`)
| Metric | How it's calculated |
|--------|---------------------|
| Failover time | (pings sent − pings received) × 10 ms, the brief's formula |
| Longest outage | time between the last reply before the gap and the first reply after |
| VRRP transition | first VRRP advert from acc2 (10.10.10.3) after the failure, minus failure time |
| OSPF detection | first "AdjChg … Full ->" log line after the failure, minus failure time |
| OSPF convergence | last OSPF route change in any router after the failure, minus failure time |
| TCP dip | baseline throughput vs. minimum after the failure; seconds below 10 % of baseline; time to get back to 80 % |

`summarize.py` averages repeated runs (mean ± standard deviation) and draws the comparison chart.

### F8 — BFD
FRR's `bfdd` with profile `fast` (100 ms transmit/receive, multiplier 3), attached to OSPF with
`ip ospf bfd`. Show it: `docker exec clab-resnet-core1 vtysh -c "show bfd peers"` (only in the
bfd profile).

### F9 — ECMP
`scripts/ecmp.sh on` sets every core link cost to 10. Show it:
`vtysh -c "show ip route 10.20.20.0/24"` lists **two** next hops. A link failure now only
affects flows hashed onto that link.

### F10 — Anycast service
Both servers have 10.99.99.99 on their loopback. dc1 and dr1 have a static route to it and
redistribute it into OSPF as an external route (type E2) with metric 10 vs. 100. Show it:
`curl http://10.99.99.99/` → "Served by PRIMARY-DC"; after a site failure → "Served by DR-SITE".

### F11 — rsync replication
srv2 runs an rsync daemon; srv1 pushes `/srv/data` to it every few seconds.
`scripts/replicate.sh demo` creates files, replicates them, fails the DC and fetches the files
from the DR through the same anycast IP.

### F12 — Ansible configuration backup
`ansible/backup.yml` connects to each router through Docker, runs `show running-config` and
saves it to `backups/<date>/<router>.conf`. `restore.yml` pushes a backup back with
`frr-reload.py`, which applies only the differences.

---

## Part 8 — Expected results and how to interpret them

| Silent failure | default | tuned | bfd |
|----------------|---------|-------|-----|
| (a) access router | 30–40 s | 3–4 s | ≈0.3–0.5 s |
| (b) core link | 30–40 s | 3–4 s | ≈0.3–0.5 s |
| (c) primary site | 30–40 s | 3–4 s | ≈0.3–0.5 s, but the **TCP flow breaks** |

Use **your own measured numbers** in the report; these are what theory predicts.

Key insights for the report and viva:
1. **Detection dominates.** Reaction (SPF and routing update) takes tens of ms; detection takes
   seconds. Tuning detection gives the biggest improvement.
2. **The slowest protocol sets the outage.** In scenario (a), VRRP fixes the outgoing path
   quickly, but the return path depends on OSPF. Both must be tuned together.
3. **Hard failures are fast regardless of timers.** Link-down is noticed immediately. The
   timers only matter for silent failures, and those are the dangerous ones in production.
4. **Network failover ≠ application failover.** In the site failure, packets reach the DR
   within a second, but the TCP connection still breaks because srv2 has never seen that
   connection and replies with a reset. Applications need to reconnect, or session state must
   be replicated.
5. **Trade-off:** faster timers mean more control traffic, more CPU and more risk of false
   alarms on a congested link (the network declares a healthy neighbour dead, which causes
   flapping).

---

## Part 9 — Questions your instructor may ask (with answers)

**Q1. What problem does this project solve?**
It shows how long users are actually cut off when part of a redundant network fails, and how
much that time depends on failure-detection settings rather than on the redundancy itself.

**Q2. Why do we need VRRP? Can't OSPF handle it?**
End hosts don't run OSPF. A PC has one static default gateway. VRRP makes two routers share
one gateway IP and MAC, so the host doesn't need to know anything changed.

**Q3. What's the difference between VRRP and HSRP?**
HSRP is Cisco-proprietary; VRRP is an open IETF standard (RFC 5798). The ideas are the same:
virtual IP, active/standby, priorities. VRRP's virtual MAC is `00:00:5e:00:01:XX`; HSRP's
is `00:00:0c:07:ac:XX`.

**Q4. How does the PC keep working after failover if it never re-ARPs?**
The virtual MAC moves with the virtual IP. The new Master sends a gratuitous ARP so the
**switch** updates its MAC table; the PC's ARP entry stays valid.

**Q5. How is the VRRP takeover time calculated?**
Master_Down_Interval = 3 × Advertisement_Interval + Skew_Time, with
Skew_Time = (256 − priority) × Advertisement_Interval / 256. With 1 s and priority 100: 3.61 s.

**Q6. What's preemption? Is it good or bad?**
The higher-priority router takes the Master role back when it returns. Good: traffic goes back
to the preferred path. Bad: it causes a second, small disruption. Many networks add a preempt
delay so the router is fully ready first.

**Q7. Why OSPF and not RIP or BGP?**
OSPF is the standard link-state IGP for one organisation (intra-AS). It converges faster than
RIP, supports costs and ECMP, and isn't limited to 15 hops. BGP is for routing between
organisations (inter-AS).

**Q8. Explain the hello and dead intervals.**
Hellos are sent every hello interval (10 s). If no hello arrives within the dead interval
(40 s), the neighbour is declared down. Both values must match on both ends or the adjacency
won't form.

**Q9. Why not just set OSPF hello to 1 ms?**
OSPF's minimum normal hello is 1 s (FRR also offers sub-second "fast hellos"), and hellos are
processed by the routing process. Too fast risks false failures under CPU load. BFD is designed
for fast detection: lightweight and independent of the routing protocol.

**Q10. What exactly is BFD and how does it work with OSPF?**
A simple hello protocol between two neighbours with millisecond timers. Detection time =
interval × multiplier = 100 ms × 3 = 300 ms. When BFD declares the neighbour down, it notifies
OSPF, which tears the adjacency down at once and reroutes.

**Q11. What's convergence time?**
The time from the failure until every router has the new correct routes. It's detection +
LSA flooding + SPF calculation + routing-table update. We measured the last routing-table
change on any router.

**Q12. How do you measure the outage so precisely?**
One ping every 10 ms with timestamps. Every missing reply = 10 ms without service. The brief's
formula is lost pings × interval. We also check the time gap between the last and first
successful replies.

**Q13. Why did you need a "silent" failure?**
In containerlab, if a container is stopped the neighbour's interface goes down instantly, so
detection would always be immediate and timers would never matter. Real failures (a crashed
router, a broken provider circuit) often keep the interface up. We simulate that by dropping
all traffic (tc netem) while the link stays up.

**Q14. What's `tc netem`?**
Linux Traffic Control's network emulator. It can add delay, loss or corruption to an interface.
We use `loss 100%` to make a link or router silently drop everything.

**Q15. Why does the gateway-failure test take 30–40 s with default timers, when VRRP switches in 3.6 s?**
The server's replies come back through core1, which still believes acc1 is alive and sends them
there, so they're lost until OSPF's dead timer expires. The user's outage is the slower of VRRP
and OSPF.

**Q16. What is ECMP and how does it decide which path a packet takes?**
Equal-Cost Multi-Path installs several equal-cost routes. A hash of the packet's addresses (and
ports) picks the path, so a flow stays on one path and isn't reordered.

**Q17. What is anycast? How does it differ from unicast?**
The same IP is announced from several places and routing delivers you to the nearest or best
one. Unicast IP = exactly one host. DNS root servers and CDNs use anycast.

**Q18. Why did the TCP flow break in the site failure, while ping recovered?**
Ping is stateless; each echo is independent. TCP has connection state on the server. The DR
server never saw this connection, so it answers with a RST. Keeping sessions alive needs state
replication or the client must reconnect.

**Q19. Why rsync? What would happen without it?**
Without replication the DR server would have old or no data after failover. rsync copies only
changed files. In real life you would also use database replication, and the replication
interval sets how much data you could lose (the RPO).

**Q20. Why Ansible for backup?**
After a failure or a bad change you need a known-good configuration. Ansible collects all
router configs automatically and can push them back. It needs no agent on the routers: we use
the raw module through the Docker connection.

**Q21. What's FRRouting? Is it used in industry?**
An open-source routing suite (a successor to Quagga) used in real products, data-centre
switches (SONiC, Cumulus) and cloud networks. Its `vtysh` CLI is very similar to Cisco IOS.

**Q22. Why containers instead of GNS3 virtual machines?**
They're lighter (12 nodes run comfortably on a laptop), deploy in seconds, the whole topology
is a text file, and every test can be scripted and repeated identically.

**Q23. How do you know the timestamps from different routers are comparable?**
All containers run on the same Linux kernel and share one system clock, so there's no clock
drift between devices.

**Q24. What's the OSPF cost and how did you choose it?**
A metric per interface; the path with the lowest total cost wins. We set 10 on the primary
path and 20/30 on backups so the normal path is predictable and the tests break the path
actually in use.

**Q25. What is the virtual MAC for VRID 10 and why?**
`00:00:5e:00:01:0a`. RFC 5798 reserves `00-00-5E-00-01-XX` for IPv4 VRRP, and XX is the VRID
in hex (10 = 0x0a).

**Q26. What OSPF network type did you use and why?**
Point-to-point on router-to-router links. With only two routers on a link there's no need to
elect a DR/BDR, so adjacencies form faster and there's less overhead.

**Q27. What are the risks of very aggressive timers?**
False positives (a busy but healthy neighbour declared dead), route flapping, and more CPU and
bandwidth use. Tuning is a trade-off between speed and stability.

**Q28. What would you improve with more time?**
OSPF fast hellos (sub-second), IP Fast Reroute / Loop-Free Alternates (precomputed backup
paths), graceful restart, VRRP tracking (lower acc1's priority when its uplinks fail), IPv6
(OSPFv3 and VRRPv3 for IPv6), and stateful application failover.

**Q29. What did each team member do?**
Member 1: topology, addressing, OSPF, link/site failure injection, timer and BFD profiles, ECMP,
anycast. Member 2: VRRP, access-router failure, measurement harness, analysis and graphs,
rsync, Ansible.

**Q30. What does the iperf3 graph show?**
Throughput is steady before the failure, drops to zero during the outage, then recovers. TCP
can take a little longer than ping to recover because of its retransmission timeout backoff.

---

## Part 10 — If something goes wrong during the demo

| Symptom | Fix |
|---------|-----|
| `wait_converged` timeout / neighbours not Full | `sudo ./scripts/set-profile.sh default`; if still bad: `sudo containerlab destroy -t resnet.clab.yml --cleanup && sudo ./scripts/deploy.sh` |
| Both acc1 and acc2 show Master | `sudo ./scripts/vrrp-impl.sh keepalived` then `sudo ./scripts/set-profile.sh default` |
| A node left frozen after an interrupted test | `sudo ./scripts/inject.sh restore access silent` (or `link` / `site`) |
| Docker not running | `sudo service docker start` |
| Anything else in class | Show the results you prepared the day before (Part 5, step 6) |

## Part 11 — Command cheat sheet

```bash
sudo ./scripts/deploy.sh                          # start the lab
sudo ./scripts/verify.sh                          # check everything
sudo ./scripts/set-profile.sh default|tuned|bfd   # detection settings
sudo ./scripts/inject.sh fail|restore access|link|site silent|hard
sudo ./scripts/run-test.sh access|link|site silent
sudo ./scripts/run-all.sh 3 silent                # full experiment
sudo ./scripts/ecmp.sh on|off
sudo ./scripts/replicate.sh demo
docker exec -it clab-resnet-core1 vtysh           # router CLI (type exit to leave)
docker exec -it clab-resnet-h1 ping -O -i 0.1 10.20.20.10
sudo containerlab destroy -t resnet.clab.yml --cleanup   # stop the lab
```
