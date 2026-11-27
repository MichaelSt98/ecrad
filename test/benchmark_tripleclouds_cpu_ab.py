#!/usr/bin/env python3
"""Paired pre-port/current full-node CPU timings with identical instrumentation."""
import argparse
import json
from pathlib import Path
import re
import statistics
import subprocess

import benchmark_tripleclouds_node as bench


def pair_order(group):
    return ["baseline", "current"] if group % 2 == 0 else ["current", "baseline"]


def summarize_pairs(groups):
    ratios = [statistics.median(i["seconds"] for i in group["current"]["iterations"]) /
              statistics.median(i["seconds"] for i in group["baseline"]["iterations"]) for group in groups]
    return {
        "median_paired_current_over_baseline": statistics.median(ratios),
        "paired_ratios": ratios,
        **{variant+"_median_seconds": statistics.median(
            i["seconds"] for group in groups for i in group[variant]["iterations"]
        ) for variant in ["baseline", "current"]},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ["baseline-build", "current-build", "baseline-source", "config", "input", "output"]:
        parser.add_argument("--"+name, type=Path, required=True)
    parser.add_argument("--process-repeats", type=int, default=5)
    parser.add_argument("--iterations", type=int, default=10)
    parser.add_argument("--precisions", nargs="+", choices=["dp", "sp"], default=["dp", "sp"])
    parser.add_argument("--blocks", nargs="+", type=int, choices=[8, 32], default=[8, 32])
    args = parser.parse_args()
    if args.process_repeats < 2 or args.iterations < 2:
        raise ValueError("Need alternating pairs and a warm-up plus measurements")
    cores = bench.physical_cores()
    if len(cores) != 128:
        raise ValueError("CPU A/B requires visibility of all 128 physical cores")
    source = Path(__file__).resolve().parents[1]
    for name in ["ecrad_ifs_driver_blocked.F90", "ecrad_benchmark.h"]:
        if bench.sha256(source / "driver" / name) != bench.sha256(args.baseline_source / "driver" / name):
            raise ValueError("Baseline/current driver instrumentation differs")
    binary = {variant: {precision: build.resolve() / "bin" / f"ecrad_ifs_blocked_{precision}"
                        for precision in ["dp", "sp"]}
              for variant, build in [("baseline", args.baseline_build), ("current", args.current_build)]}
    fingerprints = {v: {p: bench.executable_fingerprints(path) for p, path in paths.items()}
                    for v, paths in binary.items()}
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    report = {
        "input_sha256": bench.sha256(args.input), "config_sha256": bench.sha256(args.config),
        "physical_cores": cores, "fingerprints_before": fingerprints, "cases": {},
        "current_source_revision": subprocess.check_output(
            ["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip(),
        "baseline_source_revision": subprocess.check_output(
            ["git", "-C", str(args.baseline_source), "rev-parse", "HEAD"], text=True).strip(),
        "baseline_instrumentation_status": subprocess.check_output(
            ["git", "-C", str(args.baseline_source), "status", "--short"], text=True),
        "notes": ["Baseline physics is unchanged; the two driver instrumentation files match current exactly.",
                  "Alternate baseline/current process order between paired groups on the same allocation.",
                  "128 OpenMP threads, core placement spread, first iteration discarded per process.",
                  "Ratios above one mean current CPU is slower; pair ratios expose run-order variation."],
    }
    for precision in args.precisions:
        for block in args.blocks:
            label = f"{precision}-nproma-{block}"
            config = root / f"{label}.nam"
            bench.configure(args.config, config, block, args.iterations)
            groups, reference = [], None
            for group in range(args.process_repeats):
                item = {"order": pair_order(group)}
                outputs = {}
                for variant in item["order"]:
                    output = root / f"{label}-{variant}-{group}.nc"
                    log = root / f"{label}-{variant}-{group}.log"
                    elapsed = bench.run_group(binary[variant][precision], config, [args.input],
                                              [output], [log], root, None, 128)
                    if re.findall(r"PERF_CPU_THREADS\s+(\d+)", log.read_text()) != ["128"]:
                        raise ValueError(f"{log}: full CPU team not confirmed")
                    item[variant] = {"iterations": bench.timing([log], args.iterations),
                                     "process_elapsed_seconds": elapsed}
                    outputs[variant] = output
                if reference is None:
                    reference = outputs["baseline"]
                # Each CPU result covers the entire input, not disjoint shards.
                item["max_abs_errors"] = {
                    variant: bench.compare(reference, [output]) for variant, output in outputs.items()
                }
                groups.append(item)
                report["cases"][label] = {"groups": groups, **summarize_pairs(groups)}
                (root / "results.json").write_text(json.dumps(report, indent=2))
            print(label, summarize_pairs(groups), flush=True)
    report["fingerprints_after"] = {
        v: {p: bench.executable_fingerprints(path) for p, path in paths.items()} for v, paths in binary.items()}
    if report["fingerprints_after"] != fingerprints:
        raise ValueError("CPU executable or library changed during A/B")
    (root / "results.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
