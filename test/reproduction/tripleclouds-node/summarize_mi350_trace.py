#!/usr/bin/env python3
"""Attribute rocprofv3 CSV events to the warmed-up driver iterations."""

import argparse
from bisect import bisect_right
from collections import Counter
import csv
from pathlib import Path
import re
import statistics


def union_duration(intervals):
    """Count overlapping trace events only once."""
    duration = 0
    right = 0
    for start, end in sorted(intervals):
        duration += max(0, end - max(start, right))
        right = max(right, end)
    return duration


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver_log", type=Path, help="Driver log with PERF_BOUNDS records")
    parser.add_argument("trace_directory", type=Path, help="rocprofv3 CSV output for one rank")
    parser.add_argument("--top", type=int, default=15)
    args = parser.parse_args()

    intervals = [(int(start), int(end)) for iteration, start, end, rate in re.findall(
        r"PERF_BOUNDS\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", args.driver_log.read_text()
    ) if int(iteration) > 1 and int(rate) == 1_000_000_000]
    if not intervals or intervals != sorted(intervals):
        parser.error("Expected ordered warmed-up PERF_BOUNDS in nanoseconds")
    starts = [start for start, _ in intervals]
    wall = [end - start for start, end in intervals]
    device_activity = [[] for _ in intervals]
    print(f"Traced iteration median: {statistics.median(wall)/1e6:.3f} ms")

    for kind, field in (("kernel", "Kernel_Name"), ("memory_copy", "Direction"),
                        ("memory_allocation", "Operation"), ("scratch_memory", "Operation")):
        traces = list(args.trace_directory.rglob(f"*_{kind}_trace.csv"))
        if not traces:
            continue
        if len(traces) != 1:
            parser.error(f"Expected trace of one rank, got {len(traces)} files for {kind}")
        durations = Counter()
        counts = Counter()
        kernel_resources = {}
        with traces[0].open(newline="") as stream:
            for row in csv.DictReader(stream):
                start = int(row["Start_Timestamp"])
                end = int(row["End_Timestamp"])
                i = bisect_right(starts, start) - 1
                if i < 0 or start >= intervals[i][1]:
                    continue
                if kind in ("kernel", "memory_copy"):
                    device_activity[i].append((start, min(end, intervals[i][1])))
                name = row[field]
                # Remove the build-specific device-side file identifier.
                name = re.sub(r".*__omp_offloading_[0-9a-f]+_[0-9a-f]+_", "", name).rstrip(")")
                durations[name] += end - start
                counts[name] += 1
                if kind == "kernel":
                    kernel_resources.setdefault(name, set()).add((
                        row["VGPR_Count"], row["Workgroup_Size_X"], row["Scratch_Size"]
                    ))
        n = len(intervals)
        print(f"{kind}: {sum(durations.values())/n/1e6:.3f} ms and {sum(counts.values())/n:.1f} events/iteration")
        for name, duration in durations.most_common(args.top):
            resources = ""
            if name in kernel_resources:
                modes = sorted("/".join(values) for values in kernel_resources[name])
                resources = f" [VGPR/threads/scratch bytes: {', '.join(modes)}]"
            print(f"  {duration/n/1e6:8.3f} ms {counts[name]/n:7.1f} events  {name}{resources}")

    active = [union_duration(items) for items in device_activity]
    uncovered = [elapsed - busy for elapsed, busy in zip(wall, active)]
    print(f"Median covered by kernel or copy events: {statistics.median(active)/1e6:.3f} ms")
    print(f"Median outside those events: {statistics.median(uncovered)/1e6:.3f} ms "
          "(not a host-overhead measurement)")


if __name__ == "__main__":
    main()
