#!/usr/bin/env python3
"""Generate the FRR (and keepalived fallback) configs from one addressing table.

Run from the project root:  python3 tools/gen_configs.py
Edit the tables below and re-run if you change the addressing plan.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CFG = ROOT / "configs"

# router -> (router-id/loopback, interfaces)
# interface tuple: (ifname, ip/prefix, role, cost, description)
#   role: "p2p" = OSPF point-to-point core link, "stub" = passive LAN, "lan-vrrp" = VRRP LAN
ROUTERS = {
    "acc1": ("10.255.0.1", [
        ("eth1", "10.10.10.2/24", "lan-vrrp", 10, "user-LAN"),
        ("eth2", "10.0.0.1/30",   "p2p", 10, "to-core1"),
        ("eth3", "10.0.0.5/30",   "p2p", 20, "to-core2"),
    ]),
    "acc2": ("10.255.0.2", [
        ("eth1", "10.10.10.3/24", "lan-vrrp", 10, "user-LAN"),
        ("eth2", "10.0.0.9/30",   "p2p", 30, "to-core1"),
        ("eth3", "10.0.0.13/30",  "p2p", 30, "to-core2"),
    ]),
    "core1": ("10.255.0.11", [
        ("eth1", "10.0.0.2/30",  "p2p", 10, "to-acc1"),
        ("eth2", "10.0.0.10/30", "p2p", 30, "to-acc2"),
        ("eth3", "10.0.0.21/30", "p2p", 10, "to-dc1"),
        ("eth4", "10.0.0.29/30", "p2p", 10, "to-dr1"),
        ("eth5", "10.0.0.17/30", "p2p", 10, "to-core2"),
    ]),
    "core2": ("10.255.0.12", [
        ("eth1", "10.0.0.6/30",  "p2p", 20, "to-acc1"),
        ("eth2", "10.0.0.14/30", "p2p", 30, "to-acc2"),
        ("eth3", "10.0.0.25/30", "p2p", 20, "to-dc1"),
        ("eth4", "10.0.0.33/30", "p2p", 20, "to-dr1"),
        ("eth5", "10.0.0.18/30", "p2p", 10, "to-core1"),
    ]),
    "dc1": ("10.255.0.21", [
        ("eth1", "10.0.0.22/30",  "p2p", 10, "to-core1"),
        ("eth2", "10.0.0.26/30",  "p2p", 20, "to-core2"),
        ("eth3", "10.20.20.1/24", "stub", 10, "primary-DC-LAN"),
    ]),
    "dr1": ("10.255.0.31", [
        ("eth1", "10.0.0.30/30",  "p2p", 10, "to-core1"),
        ("eth2", "10.0.0.34/30",  "p2p", 20, "to-core2"),
        ("eth3", "10.30.30.1/24", "stub", 10, "DR-site-LAN"),
    ]),
}

VRRP = {"acc1": 200, "acc2": 100}           # priorities
VRID, VIP = 10, "10.10.10.1"
ANYCAST = {"dc1": ("10.20.20.10", 10), "dr1": ("10.30.30.10", 100)}  # next-hop, E2 metric


def frr_conf(name: str) -> str:
    rid, ifaces = ROUTERS[name]
    out = [
        "frr version 9.1",
        "frr defaults traditional",
        f"hostname {name}",
        "log file /tmp/frr.log informational",
        "log timestamp precision 6",
        "service integrated-vtysh-config",
        "!",
        "! BFD profile used by the 'bfd' measurement profile (100 ms x 3 = 300 ms detection)",
        "bfd",
        " profile fast",
        "  detect-multiplier 3",
        "  receive-interval 100",
        "  transmit-interval 100",
        " exit",
        "exit",
        "!",
        "interface lo",
        f" ip address {rid}/32",
        " ip ospf area 0",
        "exit",
        "!",
    ]
    for ifn, addr, role, cost, desc in ifaces:
        out += [f"interface {ifn}", f" description {desc}", f" ip address {addr}",
                " ip ospf area 0", f" ip ospf cost {cost}"]
        if role == "p2p":
            out += [" ip ospf network point-to-point",
                     " ip ospf hello-interval 10",
                     " ip ospf dead-interval 40"]
        else:
            out += [" ip ospf passive"]
        if role == "lan-vrrp":
            out += [f" vrrp {VRID} version 3",
                    f" vrrp {VRID} priority {VRRP[name]}",
                    f" vrrp {VRID} preempt",
                    f" vrrp {VRID} advertisement-interval 1000",
                    f" vrrp {VRID} ip {VIP}"]
        out += ["exit", "!"]
    if name in ANYCAST:
        nh, _ = ANYCAST[name]
        out += [f"ip route 10.99.99.99/32 {nh}", "!"]
    out += ["router ospf", f" ospf router-id {rid}", " log-adjacency-changes detail",
            " maximum-paths 4",
            " timers throttle spf 0 50 5000"]
    if name in ANYCAST:
        out += [f" redistribute static metric {ANYCAST[name][1]} metric-type 2"]
    out += ["exit", "!", "end", ""]
    return "\n".join(out)


def keepalived_conf(name: str) -> str:
    prio = VRRP[name]
    state = "MASTER" if prio > 100 else "BACKUP"
    return f"""# keepalived fallback for VRRP (use only if FRR vrrpd macvlan/protodown is
# unsupported by your kernel). Enable with: sudo ./scripts/vrrp-impl.sh keepalived
global_defs {{
    router_id {name}
    vrrp_garp_master_delay 1
    vrrp_garp_master_refresh 0
}}
vrrp_instance LAN {{
    state {state}
    interface eth1
    use_vmac vrrp4-{VRID}
    vmac_xmit_base
    virtual_router_id {VRID}
    version 3
    priority {prio}
    advert_int 1
    virtual_ipaddress {{
        {VIP}/24 dev vrrp4-{VRID}
    }}
}}
"""


def main() -> None:
    for name in ROUTERS:
        d = CFG / name
        d.mkdir(parents=True, exist_ok=True)
        (d / "frr.conf").write_text(frr_conf(name), newline="\n")
        if name in VRRP:
            (d / "keepalived.conf").write_text(keepalived_conf(name), newline="\n")
    print("configs written to", CFG)


if __name__ == "__main__":
    main()
