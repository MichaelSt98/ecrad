#!/usr/bin/env python3
"""Full-node DP ecCKD/Tripleclouds benchmark; independent processes per GPU.

Run inside an exclusive allocation exposing every physical core and four GPUs.
The benchmark-instrumented driver synchronizes GPU processes before each
iteration. NPROMA is 8/32 for CPU and 32/1024 for GPU. Input sharding avoids
the blocked driver's ignored column-subset settings.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile
import time

import netCDF4
import numpy as np


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def executable_fingerprints(binary):
    """Include local radiation/profiling libraries, not just the executable."""
    binary = binary.resolve()
    libraries = subprocess.check_output(["ldd", str(binary)], text=True)
    paths = [binary, *[Path(p).resolve() for p in re.findall(
        r"(?:libecrad\S*|libdrhook_dummy\S*)\s+=>\s+(/\S+)", libraries)]]
    return {str(path): sha256(path) for path in paths}


def physical_cores():
    cores = {}
    for cpu in sorted(os.sched_getaffinity(0)):
        root = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology")
        key = (
            (root / "physical_package_id").read_text().strip(),
            (root / "core_id").read_text().strip(),
        )
        cores.setdefault(key, cpu)
    return list(cores.values())


def select_gpu_cores(cores, topology, device_order):
    """Choose a distinct allowed physical core local to each selected GPU."""
    affinity = {}
    for line in topology.splitlines():
        fields = line.split()
        if (len(fields) >= 4 and re.fullmatch(r"GPU\d+", fields[0])
                and re.fullmatch(r"\d+(?:-\d+)?(?:,\d+(?:-\d+)?)*", fields[-3])):
            cpus = set()
            for item in fields[-3].split(","):
                ends = list(map(int, item.split("-")))
                cpus.update(range(ends[0], ends[-1] + 1))
            affinity[int(fields[0][3:])] = cpus
    chosen = []
    for gpu in device_order:
        matches = [cpu for cpu in cores if cpu in affinity.get(gpu, set()) and cpu not in chosen]
        if not matches:
            raise ValueError(f"No allowed physical host core local to GPU {gpu}")
        chosen.append(matches[0])
    return chosen


def gpu_binding(cores, count):
    topology = subprocess.check_output(["nvidia-smi", "topo", "-m"], text=True)
    devices = subprocess.check_output(
        ["nvidia-smi", "--query-gpu=index,uuid", "--format=csv,noheader,nounits"], text=True
    )
    uuids = {int(row.split(",")[0]): row.split(",")[1].strip() for row in devices.splitlines() if row.strip()}
    visible = os.environ.get("CUDA_VISIBLE_DEVICES")
    order = sorted(uuids)
    if visible:
        order = []
        for item in visible.split(","):
            item = item.strip()
            matches = [i for i, uuid in uuids.items() if uuid.startswith(item)]
            order.append(int(item) if item.isdigit() else matches[0] if len(matches) == 1 else -1)
    if len(order) != count or len(set(order)) != count:
        raise ValueError("Allocation does not expose the requested distinct GPUs")
    return select_gpu_cores(cores, topology, order), order, topology


def shard_input(source, root, count):
    paths = []
    with netCDF4.Dataset(source) as src:
        ncol = len(src.dimensions["column"])
        boundaries = np.linspace(0, ncol, count + 1, dtype=int)
        for rank, (start, stop) in enumerate(zip(boundaries[:-1], boundaries[1:])):
            path = root / f"input-gpu-{rank}.nc"
            with netCDF4.Dataset(path, "w") as dst:
                dst.setncatts(src.__dict__)
                for name, dim in src.dimensions.items():
                    dst.createDimension(name, int(stop - start) if name == "column" else len(dim))
                for name, var in src.variables.items():
                    attrs = dict(var.__dict__)
                    kwargs = {}
                    if "_FillValue" in attrs:
                        kwargs["fill_value"] = attrs.pop("_FillValue")
                    target = dst.createVariable(name, var.dtype, var.dimensions, **kwargs)
                    target.setncatts(attrs)
                    selection = tuple(slice(int(start), int(stop)) if d == "column" else slice(None)
                                      for d in var.dimensions)
                    target[...] = var[selection] if var.dimensions else var[...]
            paths.append(path)
    return paths, ncol


def configure(template, output, block, iterations):
    text = Path(template).read_text()
    for name, value in [("nblocksize", block), ("nrepeat", iterations), ("nwarmup", 1)]:
        text, count = re.subn(rf"(?mi)^(\s*{name}\s*=\s*)[^,\n]+", rf"\g<1>{value}", text)
        if count != 1:
            raise ValueError(f"Expected exactly one {name} setting")
    output.write_text(text)


def compare(reference, candidates, enforce_flux_tolerances=True):
    reports = {}
    with netCDF4.Dataset(reference) as ref:
        datasets = [netCDF4.Dataset(p) for p in candidates]
        try:
            if any(set(d.variables) != set(ref.variables) for d in datasets):
                raise ValueError("Output variable names differ")
            for name, var in ref.variables.items():
                if not np.issubdtype(var.dtype, np.number):
                    continue
                expected = np.ma.asarray(var[:])
                values = [np.ma.asarray(d[name][:]) for d in datasets]
                if "column" in var.dimensions:
                    actual = np.ma.concatenate(values, axis=var.dimensions.index("column"))
                else:
                    actual = values[0]
                    if any(not np.ma.allequal(actual, value) for value in values[1:]):
                        raise ValueError(f"{name}: replicated output differs between ranks")
                if expected.shape != actual.shape or not np.array_equal(
                    np.ma.getmaskarray(expected), np.ma.getmaskarray(actual)
                ):
                    raise ValueError(f"{name}: shape or mask differs")
                if not np.all(np.isfinite(actual.compressed())):
                    raise ValueError(f"{name}: non-finite output")
                error = np.ma.asarray(np.ma.abs(expected.astype("f8") - actual.astype("f8")))
                maximum = float(error.max()) if error.count() else 0.0
                # Additional DP benchmark gates, not changes to CTest thresholds.
                limit = 1.0e-7 if "derivative" in name else 1.0e-5 if "flux" in name else 0.0
                reports[name] = maximum
                if maximum > limit and (enforce_flux_tolerances or
                                         not ("derivative" in name or "flux" in name)):
                    raise ValueError(f"{name}: {maximum} exceeds benchmark limit {limit}")
        finally:
            for dataset in datasets:
                dataset.close()
    return reports


def run_group(binary, config, inputs, outputs, logs, barrier, gpu_cores, threads, batch_blocks=0):
    processes, streams = [], []
    started = time.monotonic()
    try:
        for rank, (input_path, output, log) in enumerate(zip(inputs, outputs, logs)):
            env = dict(os.environ, OMP_NUM_THREADS=str(threads), OMP_DYNAMIC="FALSE",
                       OMP_PLACES="cores", OMP_PROC_BIND="spread",
                       OMP_TARGET_OFFLOAD="MANDATORY")
            for key in ["ECRAD_BENCHMARK_BARRIER_DIR", "ECRAD_BENCHMARK_RANK", "ECRAD_BENCHMARK_SIZE"]:
                env.pop(key, None)
            for key in ["ECRAD_FULL_BATCH_SIZE", "ECRAD_ACC_RESIDENT_FIELDS"]:
                env.pop(key, None)
            affinity = None
            if gpu_cores:
                env.update(ACC_DEVICE_TYPE="nvidia", ACC_DEVICE_NUM=str(rank), CUDA_DEVICE_ORDER="PCI_BUS_ID",
                           ECRAD_BENCHMARK_BARRIER_DIR=str(barrier),
                           ECRAD_BENCHMARK_RANK=str(rank), ECRAD_BENCHMARK_SIZE=str(len(inputs)))
                cpu = gpu_cores[rank]
                affinity = lambda cpu=cpu: os.sched_setaffinity(0, {cpu})
                if batch_blocks:
                    env.update(ECRAD_FULL_BATCH_SIZE=str(batch_blocks), ECRAD_ACC_RESIDENT_FIELDS="1")
            stream = open(log, "w")
            streams.append(stream)
            processes.append(subprocess.Popen([str(binary), str(config), str(input_path), str(output)],
                                              env=env, stdout=stream, stderr=subprocess.STDOUT,
                                              preexec_fn=affinity))
        results = [p.wait(timeout=1800) for p in processes]
        if any(results):
            raise RuntimeError(f"Driver failed: {results}; inspect {logs}")
    finally:
        for process in processes:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
        for stream in streams:
            stream.close()
    return time.monotonic() - started


def timing(logs, iterations):
    ranks = []
    for log in logs:
        rows = {}
        for it, start, end, rate in re.findall(
            r"PERF_BOUNDS\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", log.read_text()
        ):
            rows[int(it)] = tuple(map(int, (start, end, rate)))
        if set(rows) != set(range(1, iterations + 1)):
            raise ValueError(f"{log}: missing synchronized benchmark bounds")
        ranks.append(rows)
    result = []
    for it in range(2, iterations + 1):  # First iteration is warm-up.
        rates = {rank[it][2] for rank in ranks}
        if len(rates) != 1:
            raise ValueError("Incompatible benchmark clock rates")
        rate = rates.pop()
        result.append({
            "seconds": (max(rank[it][1] for rank in ranks) - min(rank[it][0] for rank in ranks)) / rate,
            "start_skew_seconds": (max(rank[it][0] for rank in ranks) - min(rank[it][0] for rank in ranks)) / rate,
        })
    return result


def benchmark_cases(gpu_only=False, tiles=None, no_resident=False):
    if tiles and (len(set(tiles)) != len(tiles) or
                  any(tile < 32 or tile % 32 for tile in tiles)):
        raise ValueError("Execution tiles must be distinct positive multiples of logical NPROMA 32")
    cases = [] if gpu_only else [("cpu", [(8, 0), (32, 0)])]
    gpu_cases = [(32, tile // 32) for tile in tiles] if tiles else \
        [(32, 0), (1024, 0), (32, 32), (1024, 1)]
    if no_resident:
        # Backends whose driver does not implement model residency yet
        # (the OpenMP build follows with the driver milestones).
        gpu_cases = [case for case in gpu_cases if case[1] == 0]
    cases.append(("gpu", gpu_cases))
    return cases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ["gpu", "config", "input", "output"]:
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--cpu", type=Path)
    parser.add_argument("--gpu-only", action="store_true",
                        help="Reuse frozen reference outputs; do not rerun CPU cases")
    parser.add_argument("--tiles", type=int, nargs="+",
                        help="Run only logical NPROMA 32 with these resident execution tile sizes")
    parser.add_argument("--no-resident", action="store_true",
                        help="Skip the resident execution-tile GPU cases (backends whose "
                             "driver does not implement model residency yet)")
    parser.add_argument("--process-repeats", type=int, default=5)
    parser.add_argument("--iterations", type=int, default=10)
    parser.add_argument("--cores", type=int, default=128)
    parser.add_argument("--gpus", type=int, default=4)
    parser.add_argument("--precision", choices=["dp", "sp"], default="dp")
    parser.add_argument("--record-sp-baseline", action="store_true",
                        help="Report SP CPU/GPU flux differences; freeze outputs for later candidate checks")
    parser.add_argument("--gpu-reference", type=Path,
                        help="Frozen SP matrix directory; candidates must also reproduce its GPU outputs")
    parser.add_argument("--per-case-reference", action="store_true",
                        help="Validate each case against its own first repeat (per rank) instead of "
                             "the first case's output.  Required for stochastic schemes whose "
                             "sampling depends on the logical NPROMA: the benchmark drivers restart "
                             "the McICA seed at one in each model block, so cpu-nproma-8 and "
                             "cpu-nproma-32 legitimately sample different (equally valid) cloud "
                             "fields.  Within-case repeat determinism is still enforced.")
    args = parser.parse_args()
    if not args.gpu_only and args.cpu is None:
        raise ValueError("--cpu is required unless --gpu-only")
    if args.gpu_only and not args.gpu_reference:
        raise ValueError("--gpu-only requires frozen --gpu-reference")
    cases = benchmark_cases(args.gpu_only, args.tiles, args.no_resident)
    if args.precision == "dp" and (args.record_sp_baseline or args.gpu_reference):
        raise ValueError("SP reference options must not change DP benchmark validation")
    if args.precision == "sp" and args.record_sp_baseline == bool(args.gpu_reference):
        raise ValueError("SP needs exactly one of --record-sp-baseline or --gpu-reference")
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    cores = physical_cores()
    if len(cores) != args.cores:
        raise ValueError(f"Expected full-node visibility of {args.cores} physical cores, got {len(cores)}")
    if args.iterations < 2 or args.process_repeats < 1:
        raise ValueError("Need warm-up plus measurements and at least one process group")
    gpu_cores, device_order, topology = gpu_binding(cores, args.gpus)
    shards, ncol = shard_input(args.input, root, args.gpus)
    compare(args.input, shards)
    report = {
        "precision": args.precision,
        "input_sha256": sha256(args.input), "columns": ncol, "physical_cores": cores,
        "gpu_host_cores": gpu_cores, "cpu_sha256": sha256(args.cpu) if args.cpu else None,
        "gpu_sha256": sha256(args.gpu), "gpu_only": args.gpu_only,
        "gpu_device_order": device_order, "gpu_topology": topology,
        "shard_sha256": [sha256(p) for p in shards], "cases": {},
        "source_revision": subprocess.check_output(
            ["git", "-C", str(Path(__file__).resolve().parents[1]), "rev-parse", "HEAD"], text=True
        ).strip(),
        "source_status": subprocess.check_output(
            ["git", "-C", str(Path(__file__).resolve().parents[1]), "status", "--short"], text=True
        ),
    }
    report["executable_and_library_sha256"] = {
        "gpu": executable_fingerprints(args.gpu),
    }
    if args.cpu and not args.gpu_only:
        report["executable_and_library_sha256"]["cpu"] = executable_fingerprints(args.cpu)
    if args.precision == "sp":
        report["validation_note"] = (
            "SP CPU/GPU flux differences are reported, not judged against DP limits. "
            "Existing scientific CTest thresholds/exceptions are unchanged. "
            "Candidates additionally face strict saved-output checks against the frozen SP GPU baseline."
        )
        if args.gpu_reference:
            frozen = json.loads((args.gpu_reference / "results.json").read_text())
            if frozen.get("precision") != "sp" or frozen["input_sha256"] != report["input_sha256"]:
                raise ValueError("SP GPU reference precision/input mismatch")
            report["gpu_reference"] = str(args.gpu_reference.resolve())
    (root / "results.json").write_text(json.dumps(report, indent=2))
    reference = args.gpu_reference / "cpu-nproma-8-p0-r0.nc" if args.gpu_only else None
    for kind, blocks in cases:
        for block, batch_blocks in blocks:
            label = f"{kind}-nproma-{block}"
            if batch_blocks:
                label += f"-tile-{block * batch_blocks}-resident"
            config = root / f"{label}.nam"
            configure(args.config, config, block, args.iterations)
            groups = []
            for rep in range(args.process_repeats):
                inputs = [args.input] if kind == "cpu" else shards
                outputs = [root / f"{label}-p{rep}-r{r}.nc" for r in range(len(inputs))]
                logs = [root / f"{label}-p{rep}-r{r}.log" for r in range(len(inputs))]
                # Node-local files avoid shared-filesystem barrier cache delays.
                with tempfile.TemporaryDirectory(prefix="ecrad-barrier-", dir=os.environ.get("TMPDIR")) as barrier:
                    elapsed = run_group(args.cpu if kind == "cpu" else args.gpu, config, inputs,
                                        outputs, logs, barrier, gpu_cores if kind == "gpu" else None,
                                        args.cores if kind == "cpu" else 1, batch_blocks)
                for rank, log in enumerate(logs):
                    marker = "PERF_CPU_THREADS" if kind == "cpu" else "PERF_GPU_DEVICE"
                    expected = args.cores if kind == "cpu" else rank
                    actual = re.findall(rf"{marker}\s+(\d+)", log.read_text())
                    if actual != [str(expected)]:
                        raise ValueError(f"{log}: expected {marker} {expected}, got {actual}")
                    if batch_blocks and "ACC_SOURCE_RESIDENT enabled" not in log.read_text():
                        raise ValueError(f"{log}: requested resident execution tiles were not enabled")
                if args.per_case_reference:
                    # Case-local validation: repeat k vs repeat 0, per rank.
                    errors = {}
                    if rep > 0:
                        for rank in range(len(outputs)):
                            errors.update(compare(
                                root / f"{label}-p0-r{rank}.nc", [outputs[rank]],
                                enforce_flux_tolerances=(
                                    args.precision == "dp" or kind == "cpu")))
                else:
                    if reference is None:
                        reference = outputs[0]
                    errors = compare(reference, outputs, enforce_flux_tolerances=(
                        args.precision == "dp" or kind == "cpu"))
                group = {"iterations": timing(logs, args.iterations), "end_to_end_seconds": elapsed,
                         "max_abs_errors": errors}
                if args.precision == "sp" and kind == "gpu" and args.gpu_reference:
                    frozen_label = "gpu-nproma-32-tile-1024-resident" if args.tiles else label
                    group["frozen_gpu_errors"] = [
                        compare(args.gpu_reference / f"{frozen_label}-p0-r{rank}.nc", [output])
                        for rank, output in enumerate(outputs)]
                groups.append(group)
            samples = [it["seconds"] for group in groups for it in group["iterations"]]
            report["cases"][label] = {"groups": groups, "median_seconds": statistics.median(samples),
                                      "min_seconds": min(samples), "max_seconds": max(samples),
                                      "logical_nproma": block, "execution_columns": block * batch_blocks if batch_blocks else block,
                                      "resident_model": bool(batch_blocks),
                                      "columns_per_second": ncol / statistics.median(samples)}
            (root / "results.json").write_text(json.dumps(report, indent=2))
            print(label, report["cases"][label]["median_seconds"], flush=True)
    report["cpu_sha256_after"] = sha256(args.cpu) if args.cpu else None
    report["gpu_sha256_after"] = sha256(args.gpu)
    if report["cpu_sha256_after"] != report["cpu_sha256"] or report["gpu_sha256_after"] != report["gpu_sha256"]:
        raise ValueError("Executable changed during benchmark")
    report["executable_and_library_sha256_after"] = {
        "gpu": executable_fingerprints(args.gpu),
    }
    if args.cpu and not args.gpu_only:
        report["executable_and_library_sha256_after"]["cpu"] = executable_fingerprints(args.cpu)
    if report["executable_and_library_sha256_after"] != report["executable_and_library_sha256"]:
        raise ValueError("Executable or radiation/profiling library changed during benchmark")
    (root / "results.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
