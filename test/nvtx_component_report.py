#!/usr/bin/env python3
"""Exclusive host and CUDA-operation attribution from Nsight SQLite exports."""
import argparse
from collections import defaultdict
from dataclasses import dataclass
import heapq
import json
from pathlib import Path
import sqlite3
import statistics


@dataclass
class Range:
    key: int
    start: int
    end: int
    tid: int
    name: str
    parent: object = None
    depth: int = 0
    children_time: int = 0


def prepare_ranges(ranges, warmup=1):
    roots = sorted((r for r in ranges if r.name == "ecrad_it"), key=lambda r: r.start)[warmup:]
    if not roots:
        raise ValueError("No complete post-warm-up ecrad_it NVTX ranges")
    selected = [r for r in ranges if any(root.tid == r.tid and root.start <= r.start
                                        and r.end <= root.end for root in roots)]
    threads = defaultdict(list)
    for r in selected:
        r.parent = None
        r.depth = 0
        r.children_time = 0
        threads[r.tid].append(r)
    for rows in threads.values():
        rows.sort(key=lambda r: (r.start, -r.end))
        stack = []
        for r in rows:
            while stack and stack[-1].end <= r.start:
                stack.pop()
            if stack:
                if r.end > stack[-1].end:
                    raise ValueError("Crossing component ranges: cannot calculate exclusive host time")
                r.parent = stack[-1]
                r.depth = r.parent.depth + 1
                r.parent.children_time += r.end - r.start
            stack.append(r)
    return roots, selected, threads


def assign_apis(rows, threads):
    """Attribute each CUDA API to its innermost active component range."""
    positions = defaultdict(int)
    active = defaultdict(list)
    owners = {}
    for start, tid, correlation in sorted(rows):
        ranges = threads.get(tid, [])
        while positions[tid] < len(ranges) and ranges[positions[tid]].start <= start:
            r = ranges[positions[tid]]
            heapq.heappush(active[tid], (-r.start, -r.depth, r.key, r))
            positions[tid] += 1
        while active[tid] and active[tid][0][3].end <= start:
            heapq.heappop(active[tid])
        if active[tid]:
            owners[correlation] = active[tid][0][3]
    return owners


def report_database(path, warmup=1):
    with sqlite3.connect(path) as conn:
        conn.row_factory = sqlite3.Row
        tables = {row[0] for row in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if "NVTX_EVENTS" not in tables:
            raise ValueError(f"{path}: missing NVTX events; verify ENABLE_NVTX and --trace=nvtx")
        strings = dict(conn.execute("SELECT id,value FROM StringIds"))
        ranges = []
        for row in conn.execute("SELECT rowid AS range_key,* FROM NVTX_EVENTS WHERE end > start"):
            row = dict(row)
            name = row.get("text") or strings.get(row.get("textId"), "")
            if name == "ecrad_it" or name.startswith(("tc/", "ecckd/", "driver/", "radiation::")):
                ranges.append(Range(row["range_key"], row["start"], row["end"], row["globalTid"], name))
        roots, selected, threads = prepare_ranges(ranges, warmup)
        count = len(roots)
        components = defaultdict(lambda: defaultdict(float))
        for r in selected:
            item = components[r.name]
            item["calls"] += 1
            item["host_inclusive_ns"] += r.end - r.start
            item["host_exclusive_ns"] += r.end - r.start - r.children_time
        apis = []
        for table in ["CUPTI_ACTIVITY_KIND_RUNTIME", "CUPTI_ACTIVITY_KIND_DRIVER"]:
            if table in tables:
                apis.extend((r[0], r[1], r[2]) for r in conn.execute(
                    f"SELECT start,globalTid,correlationId FROM {table}"))
        owners = assign_apis(apis, threads)
        for table, kind in [("CUPTI_ACTIVITY_KIND_KERNEL", "kernel"),
                            ("CUPTI_ACTIVITY_KIND_MEMCPY", "copy"),
                            ("CUPTI_ACTIVITY_KIND_MEMSET", "memset")]:
            if table not in tables:
                continue
            for start, end, correlation in conn.execute(f"SELECT start,end,correlationId FROM {table}"):
                owner = owners.get(correlation)
                if owner is None:
                    root = next((r for r in roots if r.start <= start and end <= r.end), None)
                    if root is None:
                        continue  # Setup, warm-up or finalization activity.
                    components["gpu/unattributed"][f"gpu_{kind}_exclusive_ns"] += end - start
                    owner = root
                else:
                    components[owner.name][f"gpu_{kind}_exclusive_ns"] += end - start
                while owner is not None:
                    components[owner.name][f"gpu_{kind}_inclusive_ns"] += end - start
                    owner = owner.parent
        normalized = {}
        for name, item in components.items():
            normalized[name] = {key.replace("_ns", "_ms_per_iteration"): value / count / 1.0e6
                                for key, value in item.items() if key.endswith("_ns")}
            normalized[name]["calls_per_iteration"] = item["calls"] / count
        return {"iterations": count, "components": normalized}


def write_report(directory):
    paths = sorted(directory.glob("rank-*.sqlite"))
    if not paths:
        raise ValueError("No rank SQLite exports")
    ranks = {path.stem: report_database(path) for path in paths}
    names = sorted({name for rank in ranks.values() for name in rank["components"]})
    keys = sorted({key for rank in ranks.values() for item in rank["components"].values() for key in item})
    means = {name: {key: statistics.mean(rank["components"].get(name, {}).get(key, 0.0)
                                        for rank in ranks.values()) for key in keys} for name in names}
    result = {"ranks": ranks, "mean_per_rank_iteration": means,
              "notes": ["Profiling-enabled attribution, not a production performance sample.",
                        "Host time is elapsed time including blocking waits, NOT CPU busy time.",
                        "Exclusive host time subtracts nested component ranges.",
                        "CUDA operations are assigned by API correlation to the innermost host range.",
                        "GPU operation durations can overlap; do not add them to host times.",
                        "Inclusive columns include descendants and must not be summed.",
                        "driver/iteration_barrier is outside the benchmark timer but inside ecrad_it.",
                        "Values are per GPU rank/iteration, not summed across GPUs; "
                        "the current benchmark has 4240 columns per rank."]}
    (directory / "component-costs.json").write_text(json.dumps(result, indent=2))
    lines = ["# Component attribution", "", *["- " + note for note in result["notes"]], "",
             "| Component | Host inclusive ms/iter | Host exclusive ms/iter | GPU kernel exclusive ms/iter | GPU copy exclusive ms/iter |",
             "| --- | ---: | ---: | ---: | ---: |"]
    for name in sorted(names, key=lambda n: means[n].get("host_exclusive_ms_per_iteration", 0), reverse=True):
        v = means[name]
        lines.append(f"| {name} | {v.get('host_inclusive_ms_per_iteration',0):.3f} | "
                     f"{v.get('host_exclusive_ms_per_iteration',0):.3f} | "
                     f"{v.get('gpu_kernel_exclusive_ms_per_iteration',0):.3f} | "
                     f"{v.get('gpu_copy_exclusive_ms_per_iteration',0):.3f} |")
    (directory / "component-costs.md").write_text("\n".join(lines) + "\n")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    write_report(parser.parse_args().directory)
