#!/usr/bin/env python3
"""Estimate warmed full-node SW cost by replaying its complete solver boundary."""
import argparse
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys

import benchmark_tripleclouds_node as bench


def replay_slope(points):
    """Least-squares seconds per extra SW solve; also expose adjacent slopes."""
    points = sorted(points)
    if len(points) < 3 or len({x for x, _ in points}) != len(points):
        raise ValueError("Need at least three distinct replay counts")
    mx = statistics.mean(x for x, _ in points)
    my = statistics.mean(y for _, y in points)
    slope = sum((x-mx)*(y-my) for x, y in points) / sum((x-mx)**2 for x, _ in points)
    intercept = my-slope*mx
    adjacent = [(yb-ya)/(xb-xa) for (xa, ya), (xb, yb) in zip(points, points[1:])]
    residual = max(abs(y-(intercept+slope*x)) for x, y in points)
    return {
        "seconds_per_extra_sw_solve": slope,
        "intercept_seconds": intercept,
        "adjacent_slopes_seconds": adjacent,
        "max_fit_residual_seconds": residual,
        "passes_linearity_screen": min(adjacent) > 0 and max(adjacent) <= 1.25*min(adjacent)
                                  and residual <= .1*slope,
    }


def direct_gpu_times(log, count, iterations):
    """Sum tile-local SW work between driver iteration-end records."""
    results, first, total, tiles = [], 0.0, 0.0, 0
    for line in log.read_text().splitlines():
        if line.startswith("SW_COMPONENT_SECONDS "):
            _, actual, initial, elapsed = line.split()
            if int(actual) != count:
                raise ValueError(f"{log}: replay count mismatch")
            first += float(initial)
            total += float(elapsed)
            tiles += 1
        elif line.startswith("PERF_BOUNDS "):
            if not tiles:
                raise ValueError(f"{log}: missing direct SW timing")
            results.append({"first_solve_seconds": first, "mean_solve_seconds": total/count,
                            "extra_solve_seconds": (total-first)/(count-1) if count > 1 else None})
            first, total, tiles = 0.0, 0.0, 0
    if len(results) != iterations or tiles:
        raise ValueError(f"{log}: incomplete SW timing iterations")
    return results[1:]  # Discard warm-up just as for the node timing.


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ["cpu", "gpu", "config", "input", "output"]:
        parser.add_argument("--"+name, required=True, type=Path)
    parser.add_argument("--replays", nargs="+", type=int, default=[1, 3, 5])
    parser.add_argument("--process-repeats", type=int, default=5)
    parser.add_argument("--iterations", type=int, default=10)
    args = parser.parse_args()
    if (len(args.replays) < 3 or len(set(args.replays)) != len(args.replays)
            or any(n < 1 or n > 100 for n in args.replays)):
        raise ValueError("Need three distinct replay counts in 1:100")
    # Guard against accidentally measuring ordinary executables as replay builds.
    fingerprints = {}
    for binary in [args.cpu, args.gpu]:
        binary = binary.resolve()
        libraries = subprocess.check_output(["ldd", str(binary)], text=True)
        paths = [binary, *[Path(p).resolve() for p in re.findall(r"libecrad\S*\s+=>\s+(\S+)", libraries)]]
        if not any(b"SW component replay build requires ECRAD_SW_COMPONENT_REPLAYS" in
                   subprocess.check_output(["strings", str(path)]) for path in paths):
            raise ValueError(f"{binary}: missing ECRAD_SW_COMPONENT_REPLAY instrumentation")
        fingerprints.update({str(path): bench.sha256(path) for path in paths})
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    reports = {}
    for count in args.replays:
        env = os.environ.copy()
        env["ECRAD_SW_COMPONENT_REPLAYS"] = str(count)
        output = root / f"replays-{count}"
        command = [sys.executable, str(Path(__file__).with_name("benchmark_tripleclouds_node.py"))]
        for name in ["cpu", "gpu", "config", "input"]:
            command += ["--"+name, str(getattr(args, name).resolve())]
        command += ["--output", str(output), "--process-repeats", str(args.process_repeats),
                    "--iterations", str(args.iterations)]
        subprocess.run(command, env=env, check=True)
        reports[count] = json.loads((output / "results.json").read_text())
    baseline = root / f"replays-{args.replays[0]}" / "cpu-nproma-8-p0-r0.nc"
    for count in args.replays:
        for label, case in reports[count]["cases"].items():
            nrank = 1 if label.startswith("cpu-") else len(reports[count]["gpu_host_cores"])
            for group in range(len(case["groups"])):
                outputs = [root / f"replays-{count}" / f"{label}-p{group}-r{rank}.nc"
                           for rank in range(nrank)]
                bench.compare(baseline, outputs)
    if any(bench.sha256(Path(path)) != digest for path, digest in fingerprints.items()):
        raise ValueError("Replay executable or radiation library changed during experiment")
    result = {"binary_and_radiation_library_sha256": fingerprints, "cases": {}, "notes": [
        "Dedicated replay builds; NVTX OFF. This is a warmed incremental SW cost, not cold-call latency.",
        "The complete Tripleclouds SW boundary repeats, including region/overlap preparation, "
        "allocation, diagnostics, packing and solver-boundary transfers.",
        "Gas/cloud optics and final surface/TOA band postprocessing do not repeat.",
        "CPU uses 128 physical cores; GPU uses four synchronized ranks on contiguous equal shards.",
        "Fit node makespan versus replay count. Check adjacent slopes/residuals before interpreting parity.",
        "Do not substitute these replay-enabled results for ordinary production timing samples.",
    ]}
    for label in reports[args.replays[0]]["cases"]:
        points = [(count, reports[count]["cases"][label]["median_seconds"]) for count in args.replays]
        result["cases"][label] = {"node_time_points": points, **replay_slope(points)}
        if label.startswith("gpu-"):
            direct = {}
            for count in args.replays:
                per_iteration = []
                for group in range(len(reports[count]["cases"][label]["groups"])):
                    logs = [root / f"replays-{count}" / f"{label}-p{group}-r{rank}.log"
                            for rank in range(len(reports[count]["gpu_host_cores"]))]
                    rank_times = [direct_gpu_times(log, count, args.iterations) for log in logs]
                    per_iteration.extend({
                        key: max(rows[it][key] for rows in rank_times)
                        for key in rank_times[0][it] if rank_times[0][it][key] is not None
                    } for it in range(args.iterations-1))
                direct[count] = {key: statistics.median(row[key] for row in per_iteration)
                                 for key in per_iteration[0]}
            result["cases"][label]["direct_max_rank_work_seconds"] = direct
    result["notes"].append("Direct GPU timing sums isolated tile SW intervals per rank and reports "
                           "the median of each iteration's maximum rank work. It is NOT a synchronized "
                           "standalone SW makespan. Explicit waits exclude preceding LW work; "
                           "these dedicated timings must not replace production end-to-end samples.")
    (root / "sw-component-costs.json").write_text(json.dumps(result, indent=2))
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
