#!/usr/bin/env python3
"""Analyse one failover run directory produced by scripts/run-test.sh.

Metrics (project evaluation metrics):
  * failover time        = lost pings x ping interval        (ping -D -O -i 0.01)
  * longest outage       = gap between last reply before and first reply after the outage
  * VRRP master transition time = first advert from the backup (acc2) after the failure
  * OSPF failure detection = first 'AdjChg ... Full ->' line in any router log
  * OSPF convergence     = last OSPF kernel-route change (ip -ts monitor route) after the failure
  * TCP throughput dip   = iperf3 0.1 s intervals: baseline, minimum, time below 10 %, recovery

Usage: analyze.py <run-dir> [--no-plot]
Only the Python standard library is required; matplotlib (optional) adds timeline.png.
"""
import json
import re
import statistics
import sys
from datetime import datetime, timezone
from pathlib import Path

BACKUP_IP = "10.10.10.3"          # acc2 — becomes VRRP master when acc1 fails
VMAC = "00:00:5e:00:01:0a"         # VRRP virtual MAC for VRID 10


# ---------------------------------------------------------------- parsers
def parse_ping(path: Path):
    replies, sent, received = {}, None, None
    rx_reply = re.compile(r"^\[(\d+\.\d+)\] \d+ bytes from .*?icmp_seq=(\d+).*?time=([\d.]+)")
    rx_seq = re.compile(r"icmp_seq=(\d+)")
    rx_sum = re.compile(r"(\d+) packets transmitted, (\d+) received")
    max_seq = 0
    for line in path.read_text(errors="replace").splitlines():
        m = rx_reply.match(line)
        if m:
            seq = int(m.group(2))
            replies.setdefault(seq, (float(m.group(1)), float(m.group(3))))
        m2 = rx_seq.search(line)
        if m2:
            max_seq = max(max_seq, int(m2.group(1)))
        m3 = rx_sum.search(line)
        if m3:
            sent, received = int(m3.group(1)), int(m3.group(2))
    if sent is None:                       # ping killed before printing summary
        sent, received = max_seq, len(replies)
    return replies, sent, received


def utc(ts: str, fmt: str) -> float:
    return datetime.strptime(ts, fmt).replace(tzinfo=timezone.utc).timestamp()


def parse_frr_log(path: Path):
    """[(epoch, text)] from FRR's '2026/11/09 12:00:00.123456 OSPF: ...' lines."""
    out = []
    rx = re.compile(r"^(\d{4}/\d\d/\d\d \d\d:\d\d:\d\d(?:\.\d+)?) (.*)$")
    for line in path.read_text(errors="replace").splitlines():
        m = rx.match(line)
        if m:
            ts = m.group(1)
            out.append((utc(ts, "%Y/%m/%d %H:%M:%S.%f" if "." in ts else "%Y/%m/%d %H:%M:%S"), m.group(2)))
    return out


def parse_route_log(path: Path):
    """[(epoch, text)] from 'ip -ts monitor route' lines '[2026-11-09T12:00:00.123456] ...'."""
    out = []
    rx = re.compile(r"^\[(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+)\]\s*(.*)$")
    for line in path.read_text(errors="replace").splitlines():
        m = rx.match(line)
        if m:
            out.append((utc(m.group(1), "%Y-%m-%dT%H:%M:%S.%f"), m.group(2)))
    return out


def parse_vrrp(path: Path):
    """[(epoch, src_mac, src_ip, prio)] for VRRP adverts in 'tcpdump -tt -n -e' text."""
    out = []
    rx = re.compile(r"^(\d+\.\d+) (\S+) > \S+, .*?: (\d+\.\d+\.\d+\.\d+) > 224\.0\.0\.18: VRRPv\d.*?prio (\d+)")
    for line in path.read_text(errors="replace").splitlines():
        m = rx.match(line)
        if m:
            out.append((float(m.group(1)), m.group(2), m.group(3), int(m.group(4))))
    return out


UNIT = {"bits/sec": 1e-6, "Kbits/sec": 1e-3, "Mbits/sec": 1.0, "Gbits/sec": 1e3}


def parse_iperf(path: Path, start: float):
    """[(abs_start, abs_end, Mbit/s)] for the 0.1 s client intervals."""
    out, errors = [], []
    rx = re.compile(r"^\[\s*\d+\]\s+([\d.]+)-([\d.]+)\s+sec\s+[\d.]+\s+\w?Bytes\s+([\d.]+)\s+(\w?bits/sec)(.*)$")
    for line in path.read_text(errors="replace").splitlines():
        if "iperf3: error" in line or "unable to" in line:
            errors.append(line.strip())
        m = rx.match(line)
        if not m or "sender" in m.group(5) or "receiver" in m.group(5):
            continue
        a, b = float(m.group(1)), float(m.group(2))
        if b - a > 0.5:                     # a summary line
            continue
        out.append((start + a, start + b, float(m.group(3)) * UNIT[m.group(4)]))
    return out, errors


# ---------------------------------------------------------------- analysis
def analyze(run: Path) -> dict:
    meta = json.loads((run / "meta.json").read_text())
    t_inj = meta["t_inject_end"]
    t_end = t_inj + meta["post"]
    iv = meta["interval"]
    res = {k: meta[k] for k in ("profile", "scenario", "mode", "run", "target")}

    # --- ping
    replies, sent, received = parse_ping(run / "ping.txt")
    lost = sent - received
    res.update(pings_sent=sent, pings_received=received, pings_lost=lost,
               failover_time_ms=round(lost * iv * 1000, 1))
    seqs = sorted(replies)
    best = None  # (missing, seq_before, seq_after)
    for a, b in zip(seqs, seqs[1:]):
        if b - a > 1 and (best is None or b - a > best[0]):
            best = (b - a - 1, a, b)
    tail = sent - seqs[-1] if seqs else sent      # pings after the last reply
    if tail > 50 and (best is None or tail > best[0]):   # >0.5 s of silence at the end
        res["recovered"] = False
        best = (tail, seqs[-1], None) if seqs else None
    else:
        res["recovered"] = True
    if best:
        t0 = replies[best[1]][0]
        res["outage_lost_in_longest_gap"] = best[0]
        res["outage_start"] = t0
        if best[2] is not None:
            res["longest_outage_ms"] = round((replies[best[2]][0] - t0 - iv) * 1000, 1)
    else:
        res["outage_lost_in_longest_gap"] = 0
        res["longest_outage_ms"] = 0.0
    rtts = [r for _, r in replies.values()]
    if rtts:
        res["rtt_median_ms"] = round(statistics.median(rtts), 3)

    # --- VRRP master transition (only meaningful when acc1 fails)
    vfile = run / "vrrp.txt"
    if vfile.exists():
        adv = parse_vrrp(vfile)
        macs = sorted({mac for _, mac, _, _ in adv})
        res["vrrp_src_macs"] = macs
        res["vrrp_virtual_mac_ok"] = macs == [VMAC] if macs else None
        new_master = [t for t, _, ip, _ in adv if ip == BACKUP_IP and t >= t_inj - 0.05]
        old_master = [t for t, _, ip, _ in adv if ip != BACKUP_IP and t < t_inj]
        if new_master:
            res["vrrp_transition_ms"] = round((new_master[0] - t_inj) * 1000, 1)
        if len(old_master) > 2:
            gaps = [b - a for a, b in zip(old_master, old_master[1:])]
            res["vrrp_advert_interval_ms"] = round(statistics.median(gaps) * 1000, 1)

    # --- OSPF detection + convergence
    detect, adj_lines, bfd_lines = None, [], []
    for f in sorted(run.glob("frr-*.log")):
        for t, text in parse_frr_log(f):
            if t < t_inj - 0.05 or t > t_end:
                continue
            if "AdjChg" in text and "Full ->" in text:
                adj_lines.append((t, f.stem[4:], text))
                detect = t if detect is None else min(detect, t)
            if "BFD" in text.upper() and "down" in text.lower():
                bfd_lines.append((t, f.stem[4:], text))
    if detect is not None:
        res["ospf_detect_ms"] = round((detect - t_inj) * 1000, 1)
    if bfd_lines:
        res["bfd_down_ms"] = round((min(t for t, _, _ in bfd_lines) - t_inj) * 1000, 1)
    res["ospf_adjacency_events"] = [f"{(t - t_inj) * 1000:+.0f} ms {r}: {x.split('AdjChg:')[-1].strip()}"
                                    for t, r, x in sorted(adj_lines)]
    route_ev = []
    for f in sorted(run.glob("route-*.log")):
        for t, text in parse_route_log(f):
            if t_inj - 0.05 <= t <= t_end and "proto ospf" in text:
                route_ev.append((t, f.stem[6:], text))
    if route_ev:
        route_ev.sort()
        res["ospf_first_route_change_ms"] = round((route_ev[0][0] - t_inj) * 1000, 1)
        res["ospf_convergence_ms"] = round((route_ev[-1][0] - t_inj) * 1000, 1)
        res["ospf_route_changes"] = len(route_ev)

    # --- iperf3 TCP throughput dip
    ip_file, st_file = run / "iperf.txt", run / "iperf.start"
    if ip_file.exists() and st_file.exists():
        ivs, errs = parse_iperf(ip_file, float(st_file.read_text().split()[0]))
        before = [r for a, b, r in ivs if b <= t_inj and a >= t_inj - meta["pre"] + 1.0]
        after = [(a, b, r) for a, b, r in ivs if a >= t_inj - 0.1]
        if before:
            base = statistics.mean(before)
            res["tput_baseline_mbps"] = round(base, 1)
            if after:
                mn = min(r for _, _, r in after)
                res["tput_min_mbps"] = round(mn, 1)
                res["tput_dip_pct"] = round(100 * (1 - mn / base), 1) if base else None
                low = [(a, b) for a, b, r in after if r < 0.1 * base]
                res["tput_below10pct_s"] = round(sum(b - a for a, b in low), 2)
                rec = None
                if low:
                    last_low_end = low[-1][1]
                    rec = next((b for a, b, r in after if a >= last_low_end - 1e-6 and r >= 0.8 * base), None)
                    res["tput_recovery_ms"] = round((rec - t_inj) * 1000, 0) if rec else None
                else:
                    res["tput_recovery_ms"] = 0
            res["tput_flow_survived"] = not errs and bool(after) and after[-1][1] >= t_end - 1
        if errs:
            res["iperf_errors"] = errs[:3]
        res["_iperf"] = ivs
    res["_replies"] = replies
    res["_t_inj"] = t_inj
    return res


def plot(run: Path, res: dict) -> None:
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return
    t0 = res["_t_inj"]
    fig, (ax1, ax2) = plt.subplots(2, 1, figsize=(10, 5.5), sharex=True)
    pts = sorted(res["_replies"].values())
    ax1.scatter([t - t0 for t, _ in pts], [r for _, r in pts], s=2, color="#2a6fdb")
    ax1.axvline(0, color="#d03b3b", ls="--", lw=1)
    ax1.set_ylabel("ICMP RTT (ms)")
    ax1.set_title(f"{res['scenario']} / {res['mode']} failure, profile '{res['profile']}' — "
                  f"failover {res['failover_time_ms']:.0f} ms")
    if res.get("_iperf"):
        ax2.step([a - t0 for a, _, _ in res["_iperf"]], [r for _, _, r in res["_iperf"]],
                 where="post", color="#1a9e6a")
    ax2.axvline(0, color="#d03b3b", ls="--", lw=1, label="failure injected")
    for key, lab, col in (("vrrp_transition_ms", "VRRP master", "#8a4fd8"),
                          ("ospf_detect_ms", "OSPF detect", "#e08a1e"),
                          ("ospf_convergence_ms", "OSPF converged", "#555")):
        if res.get(key) is not None:
            for ax in (ax1, ax2):
                ax.axvline(res[key] / 1000, color=col, lw=1, ls=":", label=lab if ax is ax2 else None)
    ax2.set_ylabel("TCP throughput (Mbit/s)")
    ax2.set_xlabel("time relative to failure (s)")
    ax2.legend(loc="lower right", fontsize=8)
    fig.tight_layout()
    fig.savefig(run / "timeline.png", dpi=120)
    plt.close(fig)


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    run = Path(sys.argv[1])
    res = analyze(run)
    if "--no-plot" not in sys.argv:
        plot(run, res)
    clean = {k: v for k, v in res.items() if not k.startswith("_")}
    (run / "metrics.json").write_text(json.dumps(clean, indent=2))
    show = ["failover_time_ms", "longest_outage_ms", "pings_lost", "recovered", "vrrp_transition_ms",
            "vrrp_advert_interval_ms", "vrrp_virtual_mac_ok", "bfd_down_ms", "ospf_detect_ms",
            "ospf_convergence_ms", "tput_baseline_mbps", "tput_min_mbps", "tput_dip_pct",
            "tput_below10pct_s", "tput_recovery_ms", "tput_flow_survived"]
    print(f"--- {clean['profile']} / {clean['scenario']}-{clean['mode']} run {clean['run']} ---")
    for k in show:
        if k in clean:
            print(f"  {k:26s} {clean[k]}")
    for e in clean.get("ospf_adjacency_events", [])[:6]:
        print(f"  adj: {e}")


if __name__ == "__main__":
    main()
