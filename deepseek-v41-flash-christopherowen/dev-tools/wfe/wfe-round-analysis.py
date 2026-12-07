#!/usr/bin/env python3
"""Round-aware analysis of spark-ds41f bench receipts (round 2, handoff §4).

Per arm: per-point median ttft with its CI, the round-excursion count (rounds whose median
ttft exceeds 1.15x the run's overall median), decode tps medians, quality, and the thermal
block. Prints a table across arms so control-to-control spread can be read next to any delta.

Usage: wfe-round-analysis.py <receipt.json> [<receipt.json> ...]
"""
import json
import os
import statistics
import sys
from datetime import datetime

RATIO = 1.15


def ts(v):
    return datetime.strptime(v, "%Y%m%dT%H%M%SZ")


def rounds_of(point_samples):
    """Round median ttft per round, from the per-request records."""
    out = []
    for i, sample in enumerate(point_samples):
        reqs = [r for r in sample.get("requests", []) if r.get("ok") and r.get("ttft_s") is not None]
        if not reqs:
            continue
        out.append((i, statistics.median([r["ttft_s"] for r in reqs]), len(reqs)))
    return out


def analyse(path):
    d = json.load(open(path, encoding="utf-8"))
    decode = d["suites"]["decode"]
    samples = decode["samples"]
    all_ttft = []
    per_point = {}
    for label, point_samples in samples.items():
        medians = rounds_of(point_samples)
        if not medians:
            continue
        all_ttft.extend(r["ttft_s"] for s in point_samples for r in s.get("requests", []) if r.get("ok"))
        run_overall = statistics.median(all_ttft)          # the run's overall median, as §3 words it
        point_overall = statistics.median([m for _, m, _ in medians])
        per_point[label] = {
            "rounds": len(medians),
            "point_median_ttft": statistics.median([r["ttft_s"] for s in point_samples
                                                   for r in s.get("requests", []) if r.get("ok")]),
            "overall_round_median": point_overall,
            # two readings of the same rule: against this point's own median, and against the run's
            # overall median as §3 states it. They differ when one point sits above the run average.
            "excursions": sum(1 for _, m, _ in medians if m > RATIO * point_overall),
            "excursions_run_rule": sum(1 for _, m, _ in medians if m > RATIO * run_overall),
            "worst_round": max(medians, key=lambda x: x[1]),
        }
    excursions = sum(p["excursions"] for p in per_point.values())
    excursions_run = sum(p["excursions_run_rule"] for p in per_point.values())
    rounds_seen = sum(p["rounds"] for p in per_point.values())
    failed = sum(1 for ps in samples.values() for s in ps for r in s.get("requests", []) if not r.get("ok"))
    return {
        "path": path,
        "label": os.path.basename(path),
        "workload": d["workload"],
        "minutes": (ts(d["finished_utc"]) - ts(d["started_utc"])).total_seconds() / 60,
        "quality_passed": d["suites"]["quality"]["passed"],
        "failed_requests": failed,
        "rounds": rounds_seen,
        "excursion_rounds": excursions,
        "excursion_rounds_run_rule": excursions_run,
        "excursion_rate_pct": 100.0 * excursions / rounds_seen if rounds_seen else 0.0,
        "run_median_ttft": statistics.median(all_ttft) if all_ttft else None,
        "per_point": per_point,
        "thermal": d.get("thermal"),
        "decode_tps": {label: stats["tps"] for label, stats in decode["points"].items()
                       if "tps" in stats},
    }


def main(paths):
    runs = [analyse(p) for p in paths]
    print(f"excursion rule: round median ttft > {RATIO}x that run's overall median")
    print()
    print("| arm | minutes | quality | failed | rounds | excursion rounds (point rule / run rule) | rate | run median ttft |")
    print("|---|---:|---:|---:|---:|---:|---:|---:|")
    for r in runs:
        print(f"| {r['label']} | {r['minutes']:.1f} | {r['quality_passed']} | "
               f"{r['failed_requests']} | {r['rounds']} | {r['excursion_rounds']} / "
               f"{r['excursion_rounds_run_rule']} | {r['excursion_rate_pct']:.1f} % | "
               f"{r['run_median_ttft']:.4f} |")
    print()
    print("| arm | point | round-median ttft | CI95 (point) | excursion rounds |")
    print("|---|---|---:|---:|---:|")
    for r in runs:
        for label, p in sorted(r["per_point"].items()):
            ci = r["decode_tps"].get(label, {})
            print(f"| {r['label']} | {label} | {p['point_median_ttft']:.4f} | "
                  f"{ci.get('ci95_pct', 0):.2f} % | {p['excursions']} |")
    print()
    print("| arm | node | board max C | GPU max C | thermal slowdown ms |")
    print("|---|---|---:|---:|---:|")
    for r in runs:
        for node, t in sorted((r.get("thermal") or {}).items()):
            print(f"| {r['label']} | {node} | {t['max_system_c']:.1f} | "
                  f"{t['max_gpu_c']:.1f} | {t['thermal_slowdown_ms']:.1f} |")


if __name__ == "__main__":
    main(sys.argv[1:])
