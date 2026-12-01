#!/usr/bin/env python3
"""Aggregate every results/<profile>/<scenario-mode>/run*/metrics.json.

Writes results/summary.csv, results/summary.md and (with matplotlib) results/failover.png.
usage: summarize.py [results-dir]
"""
import csv
import json
import statistics
import sys
from pathlib import Path

METRICS = ["failover_time_ms", "longest_outage_ms", "vrrp_transition_ms", "bfd_down_ms",
           "ospf_detect_ms", "ospf_convergence_ms", "tput_dip_pct", "tput_below10pct_s",
           "tput_recovery_ms"]
PROFILES = ["default", "tuned", "bfd"]
SCEN = ["access", "link", "site"]


def main() -> None:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "results")
    groups = {}
    for f in root.glob("*/*/run*/metrics.json"):
        m = json.loads(f.read_text())
        groups.setdefault((m["profile"], m["scenario"], m["mode"]), []).append(m)
    if not groups:
        sys.exit(f"no metrics.json under {root}")

    def order(k):
        return (SCEN.index(k[1]) if k[1] in SCEN else 9, k[2],
                PROFILES.index(k[0]) if k[0] in PROFILES else 9)

    rows = []
    for key in sorted(groups, key=order):
        runs = groups[key]
        row = {"profile": key[0], "scenario": key[1], "mode": key[2], "runs": len(runs)}
        for met in METRICS:
            vals = [r[met] for r in runs if isinstance(r.get(met), (int, float))]
            row[met] = round(statistics.mean(vals), 1) if vals else ""
            row[met + "_sd"] = round(statistics.stdev(vals), 1) if len(vals) > 1 else ""
        row["all_recovered"] = all(r.get("recovered", True) for r in runs)
        rows.append(row)

    with open(root / "summary.csv", "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)

    head = ["Scenario", "Mode", "Profile", "Runs", "Failover (ms) = lost×10ms", "VRRP master (ms)",
            "OSPF detect (ms)", "OSPF converged (ms)", "TCP dip (%)", "TCP <10% (s)"]
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for r in rows:
        def f(k):
            v, sd = r[k], r[k + "_sd"]
            return "–" if v == "" else (f"{v} ± {sd}" if sd != "" else f"{v}")
        lines.append("| " + " | ".join([r["scenario"], r["mode"], r["profile"], str(r["runs"]),
                     f("failover_time_ms"), f("vrrp_transition_ms"), f("ospf_detect_ms"),
                     f("ospf_convergence_ms"), f("tput_dip_pct"), f("tput_below10pct_s")]) + " |")
    (root / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))

    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return
    modes = sorted({r["mode"] for r in rows})
    fig, axes = plt.subplots(1, len(modes), figsize=(6 * len(modes), 4), squeeze=False)
    colors = {"default": "#d03b3b", "tuned": "#e08a1e", "bfd": "#1a9e6a"}
    for ax, mode in zip(axes[0], modes):
        for i, p in enumerate(PROFILES):
            xs, ys, es = [], [], []
            for j, s in enumerate(SCEN):
                r = next((r for r in rows if r["profile"] == p and r["scenario"] == s and r["mode"] == mode), None)
                if r and r["failover_time_ms"] != "":
                    xs.append(j + (i - 1) * 0.27)
                    ys.append(max(r["failover_time_ms"], 1))
                    es.append(r["failover_time_ms_sd"] or 0)
            ax.bar(xs, ys, 0.25, yerr=es, label=p, color=colors[p], capsize=3)
        ax.set_yscale("log")
        ax.set_xticks(range(len(SCEN)), ["(a) access router", "(b) core link", "(c) primary site"])
        ax.set_ylabel("user-visible outage (ms, log)")
        ax.set_title(f"Failover time — {mode} failures")
        ax.legend(title="profile")
        ax.grid(axis="y", which="both", alpha=.3)
    fig.tight_layout()
    fig.savefig(root / "failover.png", dpi=130)
    print(f"wrote {root / 'summary.csv'}, summary.md, failover.png")


if __name__ == "__main__":
    main()
