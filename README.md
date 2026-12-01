# Resilient Enterprise Network: Redundant Paths, First-Hop Failover and Convergence

A containerlab + FRRouting lab. Two access routers share a **VRRP** virtual gateway, a dual-homed
**OSPFv2** core connects the users to a **primary data centre** and a **DR site**, and scripts
inject failures while measuring what users actually see: lost pings at 10 ms resolution, the
VRRP master change, OSPF detection and convergence, and the TCP throughput dip. Every experiment
runs under three failure-detection profiles: **default timers**, **tuned timers** and **BFD**.

Topology, addressing and link costs: [docs/addressing-plan.md](docs/addressing-plan.md)

```
 h1 ── sw ──┬── acc1 ═╗   ╔═ core1 ═╗   ╔═ dc1 ── srv1   (primary DC, 10.20.20.0/24)
            │  (VRRP)  ╠═══╣    ║    ╠═══╣
            └── acc2 ═╝   ╚═ core2 ═╝   ╚═ dr1 ── srv2   (DR site,    10.30.30.0/24)
 VIP 10.10.10.1                       anycast service 10.99.99.99 at both sites
```

## Features

| # | Feature | Where |
|---|---------|-------|
| F1 | Addressing plan and redundant topology (dual-homed access, two cores, two sites) | `resnet.clab.yml`, `docs/addressing-plan.md` |
| F2 | OSPFv2 area 0 with planned costs (deterministic primary path) | `tools/gen_configs.py` → `configs/*/frr.conf` |
| F3 | VRRPv3 first-hop redundancy (VRID 10, VIP .1, virtual MAC 00:00:5e:00:01:0a, preempt) | FRR vrrpd + `node-scripts/vrrp-macvlan.sh`; keepalived fallback |
| F4 | Failure injection: (a) access router, (b) core link, (c) whole primary site, each **silent** or **hard** | `scripts/inject.sh` |
| F5 | Timestamped measurement: `ping -D -O -i 0.01`, iperf3 at 0.1 s intervals, VRRP pcap, `ip -ts monitor route`, FRR logs | `scripts/run-test.sh` |
| F6 | Detection profiles: default (10/40 s), tuned (1/4 s), BFD (100 ms × 3) | `scripts/set-profile.sh` |
| F7 | Metrics and reports: failover time, VRRP transition, OSPF detection/convergence, TCP dip, plots | `analysis/analyze.py`, `analysis/summarize.py` |
| O1 | BFD for sub-second detection | profile `bfd` |
| O2 | ECMP across the core | `scripts/ecmp.sh on|off` |
| O3 | Anycast service IP at both sites (10.99.99.99, DC preferred) | `server-init.sh`, dc1/dr1 static + redistribute |
| O4 | rsync replication from the DC to the DR site | `scripts/replicate.sh start|demo` |
| O5 | Configuration backup and restore with Ansible | `ansible/backup.yml`, `ansible/restore.yml` |

## 1. Requirements

A **Linux** machine or VM (Ubuntu 22.04/24.04 recommended, kernel ≥ 5.15, 4 vCPU, 4 GB RAM) with:

```bash
curl -fsSL https://get.docker.com | sudo sh
bash -c "$(curl -sL https://get.containerlab.dev)"
sudo apt install -y python3 python3-matplotlib wireshark   # matplotlib/wireshark optional
```

On Windows, use a WSL2 Ubuntu distro (`wsl --install -d Ubuntu`) with Docker Engine installed
inside it, and run everything from the WSL shell. Copy the project into the Linux filesystem
(e.g. `~/resilient-network`), not `/mnt/c`, so bind mounts and permissions behave.

## 2. Deploy and verify (steps 1–3)

```bash
cd resilient-network
chmod +x scripts/*.sh node-scripts/*.sh
sudo ./scripts/deploy.sh          # builds 2 images, generates configs, deploys, waits, verifies
```

`deploy.sh` ends by running `scripts/verify.sh`, which prints and saves to `results/verify/`:

* OSPF neighbours on all 6 routers (acc 2, core 5, site 2, all `Full`)
* OSPF routing tables of acc1/core1/dc1 (primary path via core1)
* VRRP state (acc1 **Master**, acc2 **Backup**) and the macvlan protodown state
* reachability h1 → DC, h1 → DR, `curl http://10.99.99.99/` → "Served by PRIMARY-DC"
* **virtual MAC check**: h1's ARP entry for 10.10.10.1 must be `00:00:5e:00:01:0a`
* `results/verify/vrrp-verify.pcap` — open it in **Wireshark** with filter `vrrp`: the source
  MAC is `00:00:5e:00:01:0a`, destination `224.0.0.18`, VRID 10, priority 200

Useful manual commands:

```bash
docker exec -it clab-resnet-core1 vtysh                  # FRR CLI
docker exec clab-resnet-acc1 vtysh -c "show vrrp"
docker exec clab-resnet-dc1  vtysh -c "show ip ospf neighbor" -c "show ip route"
docker exec -it clab-resnet-h1 bash
```

## 3. Run one experiment (step 4)

```bash
sudo ./scripts/set-profile.sh default      # or: tuned | bfd
sudo ./scripts/run-test.sh access silent   # scenario: access | link | site ; mode: silent | hard
```

What happens: 10 s of baseline → failure injected (timestamp recorded) → 60 s (default) or
20 s (tuned/bfd) of observation → data collected → failure restored → `analyze.py` prints the
metrics and writes `results/<profile>/<scenario>-<mode>/runN/` with:

| File | Content |
|------|---------|
| `ping.txt` | `ping -D -O -i 0.01` output (epoch timestamp per reply / per missing reply) |
| `iperf.txt`, `iperf.start` | iperf3 TCP flow, 0.1 s intervals |
| `vrrp.pcap`, `vrrp.txt` | VRRP adverts + ARP seen by h1 (open the pcap in Wireshark) |
| `route-<router>.log` | `ip -ts monitor route` — every kernel route change with µs timestamp |
| `frr-<router>.log` | FRR log (µs timestamps): OSPF adjacency changes, BFD, VRRP |
| `metrics.json`, `timeline.png` | computed metrics and a ping/throughput timeline |

### Failure scenarios

| Scenario | silent (detection depends on timers) | hard (carrier loss) | Ping target |
|----------|--------------------------------------|---------------------|-------------|
| (a) access router | acc1: 100 % egress loss on all interfaces + `docker pause` (dead, links up) | all acc1 interfaces down | 10.20.20.10 |
| (b) core link | 100 % loss (netem) on acc1:eth2 ↔ core1:eth1 | acc1:eth2 down | 10.20.20.10 |
| (c) primary site | dc1 + srv1: 100 % egress loss + `docker pause` | dc1 core links down | 10.99.99.99 (anycast) |

**Why two modes?** In containerlab each link is a veth pair. If a router is stopped, its peer sees
carrier loss and OSPF reacts in milliseconds, so the timers would never matter. Real outages are
often silent: a hung control plane, a failed transceiver behind a media converter, a dead
provider circuit. The **silent** mode reproduces that, so detection really depends on the
hello/dead timers, VRRP adverts or BFD. The **hard** mode shows the best case for comparison.
`docker pause` alone is not a dead router: it freezes the processes, but the container's kernel
keeps forwarding packets and answering ping/ARP. That's why the data plane is also black-holed
with netem.
(Never use `docker stop` on a lab node: containerlab veths do not come back after a restart.)

## 4. Full experiment matrix (step 5)

```bash
sudo ./scripts/run-all.sh 3 silent     # 3 profiles × 3 scenarios × 3 runs  (~25 min)
sudo ./scripts/run-all.sh 3 both       # also the hard-failure mode          (~50 min)
```

Output: `results/summary.csv`, `results/summary.md` (mean ± sd per case) and
`results/failover.png` (outage per scenario and profile, log scale).

### Profiles

| Profile | OSPF hello/dead | BFD | VRRP advert | Theoretical detection |
|---------|-----------------|-----|-------------|-----------------------|
| default | 10 s / 40 s | off | 1000 ms | OSPF 30–40 s, VRRP 3.6 s |
| tuned | 1 s / 4 s | off | 300 ms | OSPF 3–4 s, VRRP ≈1.1 s |
| bfd | 10 s / 40 s | 100 ms × 3 | 100 ms | BFD ≈0.3 s, VRRP ≈0.36 s |

VRRP master-down interval = 3 × advert + skew, where skew = (256 − priority) / 256 × advert
(RFC 5798). For acc2 (priority 100) that is 3.61 × advert.

### Expected results (silent failures)

| Scenario | default | tuned | bfd | Why |
|----------|---------|-------|-----|-----|
| (a) access router | 30–40 s | 3–4 s | ≈0.3–0.5 s | VRRP moves the forward path in 3.6 / 1.1 / 0.36 s, but return traffic still goes core1 → acc1 until OSPF declares acc1 dead, so the user sees the **slower** of the two |
| (b) core link | 30–40 s | 3–4 s | ≈0.3–0.5 s | pure OSPF detection + SPF (`timers throttle spf 0 50 5000`) |
| (c) primary site | 30–40 s | 3–4 s | ≈0.3–0.5 s | OSPF must withdraw the DC's anycast /32 before traffic shifts to DR; the **TCP flow does not survive** because srv2 has no state for it (RST), only new connections work |

With **hard** failures the link-down event is seen immediately: (b) and (c) drop to tens of ms
with every profile, while (a) is still bounded by VRRP (the LAN goes through a switch, so acc2
gets no carrier signal). Your measured numbers go into the report; the analysis also reports
`ospf_detect_ms`, `ospf_convergence_ms` and `vrrp_transition_ms` so you can split the outage
into **detection** and **reaction**.

## 5. Optional features

```bash
sudo ./scripts/ecmp.sh on          # all core costs 10 -> ECMP, check: vtysh -c "show ip route 10.20.20.0/24"
sudo ./scripts/ecmp.sh off
sudo ./scripts/replicate.sh demo   # rsync DC->DR, then fail the DC: same anycast IP now served by DR with the replicated files
cd ansible && ansible-playbook -i inventory.yml backup.yml       # -> backups/<timestamp>/<router>.conf
ansible-playbook -i inventory.yml restore.yml -e src=../backups/<timestamp>
```

With ECMP on, a single ping flow is hashed onto one core, so a link failure only hurts the flows
hashed onto the failed link. Run the link test several times to see it.

## 6. Troubleshooting

* **acc1 and acc2 both Master / gateway MAC flapping**: your kernel cannot protodown the macvlan
  that FRR vrrpd uses (`verify.sh` shows `protodown off` on the backup). Switch to keepalived:
  `sudo ./scripts/vrrp-impl.sh keepalived && sudo ./scripts/set-profile.sh default`.
* **Adjacencies stuck in Init/ExStart**: re-run `./scripts/set-profile.sh <profile>`. Hello
  timers must match on both ends.
* **`wait_converged` timeout**: `./scripts/verify.sh` shows which router is missing neighbours.
* **Redeploy from scratch**: `sudo containerlab destroy -t resnet.clab.yml --cleanup && sudo ./scripts/deploy.sh`.
* Time sync: all containers share the host kernel clock, so timestamps in ping, tcpdump, FRR
  logs and `ip monitor` are directly comparable. The containers run with `TZ=UTC`.

## Project layout

```
resnet.clab.yml          containerlab topology (12 nodes, 14 links)
images/                  Dockerfiles: resnet-frr (FRR 9.1 + tools), resnet-host (alpine + tools)
tools/gen_configs.py     addressing table -> configs/<router>/frr.conf (+ keepalived.conf)
configs/                 generated FRR configs, daemons, vtysh.conf
node-scripts/            run inside nodes at deploy (sysctls, VRRP macvlan, switch, hosts, servers)
scripts/                 deploy, verify, set-profile, inject, run-test, run-all, ecmp, replicate, vrrp-impl
analysis/                analyze.py (per run), summarize.py (matrix + plot)
ansible/                 config backup / restore
docs/                    addressing plan, proposal
```
