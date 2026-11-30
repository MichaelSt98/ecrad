#!/usr/bin/env python3
"""Controlled RRTMG/McICA node timings: 128 physical cores versus four GPUs."""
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
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def fingerprints(binary):
    listing = subprocess.check_output(["ldd", str(binary)], text=True)
    paths = [binary.resolve(), *[Path(p).resolve() for p in re.findall(
        r"(?:libecrad\S*|libdrhook_dummy\S*)\s+=>\s+(/\S+)", listing)]]
    return {str(p): sha256(p) for p in paths}


def physical_cores():
    result = {}
    for cpu in sorted(os.sched_getaffinity(0)):
        path = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology")
        key = tuple((path / name).read_text().strip()
                    for name in ("physical_package_id", "core_id"))
        result.setdefault(key, cpu)
    return list(result.values())


def gpu_cores(cores):
    topology = subprocess.check_output(["nvidia-smi", "topo", "-m"], text=True)
    devices = subprocess.check_output(
        ["nvidia-smi", "--query-gpu=index,uuid", "--format=csv,noheader,nounits"], text=True)
    uuids = {int(line.split(",")[0]): line.split(",")[1].strip()
             for line in devices.splitlines() if line.strip()}
    visible = os.environ.get("CUDA_VISIBLE_DEVICES", ",".join(map(str, sorted(uuids))))
    order = []
    for item in visible.split(","):
        matches = [index for index, uuid in uuids.items() if uuid.startswith(item.strip())]
        order.append(int(item) if item.strip().isdigit() else matches[0] if len(matches) == 1 else -1)
    if len(order) != 4 or len(set(order)) != 4 or -1 in order:
        raise ValueError("Require four distinct visible GPUs")
    affinity = {}
    for line in topology.splitlines():
        fields = line.split()
        if (len(fields) >= 4 and re.fullmatch(r"GPU\d+", fields[0]) and
                re.fullmatch(r"\d+(?:-\d+)?(?:,\d+(?:-\d+)?)*", fields[-3])):
            allowed = set()
            for part in fields[-3].split(","):
                ends = list(map(int, part.split("-")))
                allowed.update(range(ends[0], ends[-1]+1))
            affinity[int(fields[0][3:])] = allowed
    selected = []
    for gpu in order:
        choices = [cpu for cpu in cores if cpu in affinity.get(gpu, set()) and cpu not in selected]
        if not choices:
            raise ValueError("No distinct topology-local physical host core")
        selected.append(choices[0])
    return selected, order, topology


def clone(source, output, start=None, stop=None, add_seeds=False):
    with netCDF4.Dataset(source) as src, netCDF4.Dataset(output, "w") as dst:
        dst.setncatts(src.__dict__)
        for name, dim in src.dimensions.items():
            dst.createDimension(name, stop-start if name == "column" and start is not None else len(dim))
        for name, var in src.variables.items():
            attrs = dict(var.__dict__)
            options = {"fill_value": attrs.pop("_FillValue")} if "_FillValue" in attrs else {}
            target = dst.createVariable(name, var.dtype, var.dimensions, **options)
            target.setncatts(attrs)
            selection = tuple(slice(start, stop) if d == "column" else slice(None) for d in var.dimensions)
            target[...] = var[selection] if var.dimensions else var[...]
        if add_seeds and "iseed" not in src.variables:
            dst.createVariable("iseed", "i4", ("column",))[:] = np.arange(
                1, len(src.dimensions["column"])+1, dtype=np.int32)


def compare(reference, outputs, exact=True):
    errors = {}
    with netCDF4.Dataset(reference) as ref:
        datasets = [netCDF4.Dataset(path) for path in outputs]
        try:
            if any(set(d.variables) != set(ref.variables) for d in datasets):
                raise ValueError("Output variable sets differ")
            for name, var in ref.variables.items():
                if not np.issubdtype(var.dtype, np.number):
                    continue
                expected = np.ma.asarray(var[:])
                values = [np.ma.asarray(d[name][:]) for d in datasets]
                actual = (np.ma.concatenate(values, axis=var.dimensions.index("column"))
                          if "column" in var.dimensions else values[0])
                if "column" not in var.dimensions and any(
                        not np.ma.allequal(actual, value) for value in values[1:]):
                    raise ValueError(f"{name}: replicated output differs")
                if expected.shape != actual.shape or not np.array_equal(
                        np.ma.getmaskarray(expected), np.ma.getmaskarray(actual)):
                    raise ValueError(f"{name}: shape or mask differs")
                if not np.isfinite(expected.compressed()).all() or not np.isfinite(actual.compressed()).all():
                    raise ValueError(f"{name}: nonfinite output")
                errors[name] = float(np.ma.max(np.ma.abs(expected.astype(float)-actual.astype(float)))) if expected.count() else 0.
                if exact and errors[name] != 0:
                    raise ValueError(f"{name}: saved GPU/repeated-output difference {errors[name]}")
        finally:
            for dataset in datasets:
                dataset.close()
    return errors


def configure(template, output, block, iterations, native=False):
    text = template.read_text()
    values = dict(nblocksize=str(block), nrepeat=str(iterations), nwarmup="1",
                  directory_name='"'+str(Path(__file__).resolve().parents[2] / "data")+'"',
                  do_write_double_precision="true")
    if native:
        values.update(sw_solver_name='"McICA"', lw_solver_name='"McICA"')
    for name, value in values.items():
        text, count = re.subn(rf"(?mi)^(\s*{name}\s*=\s*)[^,\n]+", rf"\g<1>{value}", text)
        if count != 1:
            raise ValueError(f"Expected one {name} setting")
    output.write_text(text)


def timing(logs, iterations):
    ranks = []
    for log in logs:
        rows = re.findall(r"PERF_BOUNDS\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", log.read_text())
        data = {int(it): tuple(map(int, (start, end, rate))) for it, start, end, rate in rows}
        if len(rows) != iterations or set(data) != set(range(1, iterations+1)):
            raise ValueError(f"{log}: incomplete or repeated timing markers")
        if any(end < start or rate <= 0 for start, end, rate in data.values()):
            raise ValueError("Invalid timing bounds")
        ranks.append(data)
    samples = []
    for it in range(2, iterations+1):
        rates = {rank[it][2] for rank in ranks}
        if len(rates) != 1:
            raise ValueError("Incompatible clock rates")
        samples.append((max(rank[it][1] for rank in ranks)-min(rank[it][0] for rank in ranks))/rates.pop())
    return samples


def run_group(binary, config, inputs, outputs, logs, cores, gpu_binding, batch, iterations,
              precision="sp"):
    processes = []
    streams = []
    with tempfile.TemporaryDirectory(prefix="mcica-barrier-", dir=os.environ.get("TMPDIR")) as barrier:
        try:
            for rank, (source, output, log) in enumerate(zip(inputs, outputs, logs)):
                env = dict(os.environ, OMP_NUM_THREADS="1" if gpu_binding else "128",
                           OMP_PLACES="cores", OMP_PROC_BIND="close",
                           OPENBLAS_NUM_THREADS="1", MKL_NUM_THREADS="1")
                for name in ("ECRAD_FULL_BATCH_SIZE", "ECRAD_ACC_RESIDENT_FIELDS",
                             "ECRAD_BENCHMARK_BARRIER_DIR", "ECRAD_BENCHMARK_RANK", "ECRAD_BENCHMARK_SIZE"):
                    env.pop(name, None)
                allowed = cores
                if gpu_binding:
                    allowed = [gpu_binding[rank]]
                    env.update(ACC_DEVICE_TYPE="nvidia", ACC_DEVICE_NUM=str(rank), CUDA_DEVICE_ORDER="PCI_BUS_ID",
                               ECRAD_BENCHMARK_BARRIER_DIR=barrier, ECRAD_BENCHMARK_RANK=str(rank),
                               ECRAD_BENCHMARK_SIZE="4")
                    if batch:
                        env.update(ECRAD_FULL_BATCH_SIZE=str(batch), ECRAD_ACC_RESIDENT_FIELDS="1")
                stream = log.open("w")
                streams.append(stream)
                processes.append(subprocess.Popen([str(binary), str(config), str(source), str(output)],
                    env=env, stdout=stream, stderr=subprocess.STDOUT,
                    preexec_fn=lambda allowed=allowed: os.sched_setaffinity(0, allowed)))
            for process in processes:
                if process.wait() != 0:
                    raise ValueError("Driver failed; inspect retained logs")
        finally:
            for process in processes:
                if process.poll() is None:
                    process.terminate()
            for process in processes:
                process.wait()
            for stream in streams:
                stream.close()
    for rank, log in enumerate(logs):
        marker = "PERF_GPU_DEVICE" if gpu_binding else "PERF_CPU_THREADS"
        expected = rank if gpu_binding else 128
        if re.findall(rf"{marker}\s+(\d+)", log.read_text()) != [str(expected)]:
            raise ValueError(f"{log}: execution probe missing/wrong")
        if re.findall(r"PERF_REAL_BYTES\s+(\d+)", log.read_text()) != [
                "4" if precision == "sp" else "8"]:
            raise ValueError(f"{log}: executable precision does not match {precision}")
        if batch and "ACC_SOURCE_RESIDENT enabled" not in log.read_text():
            raise ValueError("Requested resident tiles not enabled")
    return timing(logs, iterations)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("gpu", "input", "output"):
        parser.add_argument("--"+name, type=Path, required=True)
    parser.add_argument("--cpu", type=Path)
    parser.add_argument("--precision", choices=("sp", "dp"), default="sp")
    parser.add_argument("--config", type=Path, default=Path(__file__).with_name("benchmark_gpu.nam"))
    parser.add_argument("--gpu-only", action="store_true")
    parser.add_argument("--reference", type=Path, help="Frozen GPU matrix; required for GPU-only candidates")
    parser.add_argument("--iterations", type=int, default=10)
    parser.add_argument("--process-repeats", type=int, default=5)
    parser.add_argument("--tiles", nargs="+", type=int, default=[0, 1024, 1536, 8192],
                        help="0 is ordinary NPROMA 32; positive tiles are multiples of 32")
    args = parser.parse_args()
    if (not args.gpu_only and not args.cpu) or (args.gpu_only and not args.reference):
        parser.error("Need --cpu for baseline, or --gpu-only with --reference")
    if args.iterations < 2 or args.process_repeats < 1:
        parser.error("Need warm-up plus measured iterations")
    if len(set(args.tiles)) != len(args.tiles) or any(n < 0 or n % 32 for n in args.tiles):
        parser.error("Tiles must be distinct non-negative multiples of 32")
    if not args.reference and 0 not in args.tiles:
        parser.error("A baseline must include ordinary NPROMA 32")
    if not args.reference:
        args.tiles = [0]+[tile for tile in args.tiles if tile]
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    cores = physical_cores()
    if len(cores) != 128:
        raise ValueError("Requires 128 physical cores")
    binding, order, topology = gpu_cores(cores)
    report = {"cases": {}, "completed": False, "precision": args.precision,
              "source_input_sha256": sha256(args.input), "config_sha256": sha256(args.config),
              "gpu_host_cores": binding, "gpu_order": order, "gpu_topology": topology,
              "seed_policy": "Preserve input iseed; otherwise materialize global init_seed_simple before sharding",
              "comparison_policy": "CPU/native versus GPU errors are reports, not identical Monte Carlo realizations",
              "source_revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
              "source_status": subprocess.check_output(["git", "status", "--short"], text=True)}
    binaries = {"gpu": args.gpu.resolve()}
    if not args.gpu_only:
        binaries["cpu"] = args.cpu.resolve()
    report["fingerprints"] = {name: fingerprints(path) for name, path in binaries.items()}
    if args.reference:
        frozen = json.loads((args.reference / "results.json").read_text())
        if not frozen.get("completed") or any(report[k] != frozen[k] for k in
                ("source_input_sha256", "config_sha256", "precision")):
            raise ValueError("Frozen input/config/precision mismatch or incomplete matrix")
        full = args.reference / "input-full.nc"
        shards = [args.reference / f"input-gpu-{r}.nc" for r in range(4)]
    else:
        full = root / "input-full.nc"
        clone(args.input, full, add_seeds=True)
        with netCDF4.Dataset(full) as dataset:
            ncol = len(dataset.dimensions["column"])
        boundaries = np.linspace(0, ncol, 5, dtype=int)
        shards = [root / f"input-gpu-{r}.nc" for r in range(4)]
        for path, start, stop in zip(shards, boundaries[:-1], boundaries[1:]):
            clone(full, path, int(start), int(stop))
    with netCDF4.Dataset(full) as dataset:
        report["columns"] = len(dataset.dimensions["column"])
    report["input_sha256"] = sha256(full)
    report["shard_sha256"] = [sha256(path) for path in shards]
    report["shard_columns"] = []
    for path in shards:
        with netCDF4.Dataset(path) as dataset:
            report["shard_columns"].append(len(dataset.dimensions["column"]))
    if args.reference and (report["input_sha256"] != frozen["input_sha256"] or
                           report["shard_sha256"] != frozen["shard_sha256"]):
        raise ValueError("Frozen input files changed")
    cases = [] if args.gpu_only else [("cpu-native-8", 8, 0, True),
                                     ("cpu-native-32", 32, 0, True), ("cpu-matched-32", 32, 0, False)]
    cases += [(f"gpu-tile-{tile}", 32, tile//32, False) for tile in args.tiles]
    gpu_reference = args.reference or root
    cpu_reference = None
    for label, block, batch, native in cases:
        gpu = label.startswith("gpu")
        config = root / f"{label}.nam"
        configure(args.config, config, block, args.iterations, native)
        groups = []
        case_reference = None
        for group in range(args.process_repeats):
            inputs = shards if gpu else [full]
            outputs = [root / f"{label}-p{group}-r{r}.nc" for r in range(len(inputs))]
            logs = [path.with_suffix(".log") for path in outputs]
            samples = run_group(binaries["gpu" if gpu else "cpu"], config, inputs, outputs, logs,
                                cores, binding if gpu else None, batch, args.iterations, args.precision)
            if case_reference is None:
                case_reference = outputs
            errors = [compare(ref, [out]) for ref, out in zip(case_reference, outputs)]
            if gpu:
                errors = [compare(gpu_reference / f"gpu-tile-0-p0-r{r}.nc", [out])
                          for r, out in enumerate(outputs)]
            row = {"iterations_seconds": samples, "saved_errors": errors}
            if gpu and cpu_reference:
                row["matched_cpu_errors"] = compare(cpu_reference, outputs, exact=False)
            groups.append(row)
        if label == "cpu-matched-32":
            cpu_reference = outputs[0]
        samples = [value for group in groups for value in group["iterations_seconds"]]
        report["cases"][label] = {"median_seconds": statistics.median(samples), "groups": groups,
                                  "logical_nproma": block, "requested_execution_columns": block*batch if batch else block,
                                  "max_active_execution_columns": min(block*batch if batch else block,
                                      max(report["shard_columns"]) if gpu else report["columns"]),
                                  "sampler": "native McICA" if native else "McICA ACC"}
        (root / "results.json").write_text(json.dumps(report, indent=2))
        print(label, report["cases"][label]["median_seconds"], flush=True)
    report["fingerprints_after"] = {name: fingerprints(path) for name, path in binaries.items()}
    if report["fingerprints"] != report["fingerprints_after"]:
        raise ValueError("Executable or loaded library changed")
    report["completed"] = True
    (root / "results.json").write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
