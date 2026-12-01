# Resilient Enterprise Network: Redundant Paths, First-Hop Failover & Convergence

**CS3001 — Computer Networks (Fall 2026) | FAST-NUCES Karachi**

**Team:** Muhammad Fazeel (24K-1020), Muhammad Saad Khan (24K-0680), Fahad Zuberi (24K-0717)

---

## Deliverables Included in Repository

- `CN_Proposal.pdf` — Approved CS3001 Project Proposal
- `Technical_Report.pdf` & `TECHNICAL_REPORT.md` — Technical Report with 3×3 Experimental Evaluation
- `ARCHITECTURE.md` — Topology diagram, IPv4 addressing plan, and protocol flows
- `packet-captures/` — Wireshark `.pcapng` packet captures
- `results/` — Automated benchmark results
- `AI_DISCLOSURE.md` — AI-use disclosure statement

## Quick Start & Reproducibility

### 1. Load Kernel Module & Start Docker

```bash
sudo modprobe macvlan
sudo service docker start
```

### 2. Deploy the 12-Node Containerlab Topology

```bash
sudo ./scripts/deploy.sh

sudo docker exec clab-resnet-acc1 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24

sudo docker exec clab-resnet-acc2 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24

sudo ./scripts/verify.sh
```

### 3. Run Failover & Convergence Demonstrations

#### Continuous Monitor (Terminal 2)

```bash
sudo docker exec -it clab-resnet-h1 ping -i 0.1 10.20.20.10
```

#### Gateway Failure Under BFD (Terminal 1)

```bash
sudo ./scripts/set-profile.sh bfd

sudo docker exec clab-resnet-acc1 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24

sudo docker exec clab-resnet-acc2 sh /opt/resnet/vrrp-macvlan.sh eth1 10 10.10.10.1/24

sudo ./scripts/inject.sh fail access silent
sudo ./scripts/inject.sh restore access silent
```

#### Core Link Cut, ECMP & Site DR Failover

```bash
sudo ./scripts/inject.sh fail link silent && sudo ./scripts/inject.sh restore link silent

sudo ./scripts/ecmp.sh on && sudo ./scripts/ecmp.sh off

sudo ./scripts/replicate.sh demo
```

### 4. Teardown

```bash
sudo containerlab destroy -t resnet.clab.yml --cleanup
```