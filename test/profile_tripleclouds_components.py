#!/usr/bin/env python3
"""Synchronized four-GPU NVTX attribution, separate from performance samples."""
import argparse
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

import benchmark_tripleclouds_node as bench
from nvtx_component_report import write_report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--baseline", type=Path, required=True, help="Completed full-node matrix directory")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--iterations", type=int, default=4)
    parser.add_argument("--precision", choices=["dp", "sp"], default="dp")
    parser.add_argument("--tile", type=int, default=1024,
                        help="Resident execution columns; logical NPROMA remains 32")
    args = parser.parse_args()
    if args.tile < 32 or args.tile % 32:
        raise ValueError("Execution tile must be a positive multiple of logical NPROMA 32")
    if args.precision == "sp":
        baseline_manifest = json.loads((args.baseline / "results.json").read_text())
        if baseline_manifest.get("precision") != "sp":
            raise ValueError("SP attribution requires a frozen SP baseline")
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    cores = bench.physical_cores()
    if len(cores) != 128:
        raise ValueError("Component attribution requires a full-node allocation")
    binding, order, topology = bench.gpu_binding(cores, 4)
    config = root / "config.nam"
    bench.configure(args.baseline / "gpu-nproma-32-tile-1024-resident.nam", config, 32, args.iterations)
    wrapper = root / "nsys-driver"
    wrapper.write_text(
        '#!/bin/bash\nexec nsys profile --trace=cuda,openacc,nvtx,osrt --sample=none '
        '--cpuctxsw=none --force-overwrite=true '
        '--output="$ECRAD_PROFILE_DIR/rank-$ECRAD_BENCHMARK_RANK" '
        + shlex.quote(str(args.binary.resolve())) + ' "$@"\n'
    )
    wrapper.chmod(0o700)
    os.environ["ECRAD_PROFILE_DIR"] = str(root)
    inputs = [args.baseline / f"input-gpu-{rank}.nc" for rank in range(4)]
    outputs = [root / f"output-{rank}.nc" for rank in range(4)]
    logs = [root / f"driver-{rank}.log" for rank in range(4)]
    binary_hash = bench.sha256(args.binary)
    fingerprints = bench.executable_fingerprints(args.binary)
    with tempfile.TemporaryDirectory(prefix="ecrad-profile-barrier-", dir=os.environ.get("TMPDIR")) as barrier:
        elapsed = bench.run_group(wrapper, config, inputs, outputs, logs, barrier, binding, 1, args.tile // 32)
    errors = bench.compare(args.baseline / "cpu-nproma-8-p0-r0.nc", outputs,
                           enforce_flux_tolerances=args.precision == "dp")
    frozen_errors = None
    if args.precision == "sp":
        frozen_errors = [bench.compare(args.baseline / f"gpu-nproma-32-tile-1024-resident-p0-r{rank}.nc",
                                       [output]) for rank, output in enumerate(outputs)]
    bounds = bench.timing(logs, args.iterations)
    for rank, log in enumerate(logs):
        if f"PERF_GPU_DEVICE {rank}" not in log.read_text():
            raise ValueError(f"Missing GPU execution probe in rank {rank}")
        subprocess.run(["nsys", "export", "--type", "sqlite", "--force-overwrite=true",
                        f"--output={root / f'rank-{rank}.sqlite'}", str(root / f"rank-{rank}.nsys-rep")], check=True)
        with (root / f"nvtx-{rank}.csv").open("w") as report:
            subprocess.run(["nsys", "stats", "--report", "nvtx_sum,nvtx_gpu_proj_sum,nvtx_kern_sum",
                            "--format", "csv", str(root / f"rank-{rank}.nsys-rep")], stdout=report, check=True)
    if bench.sha256(args.binary) != binary_hash:
        raise ValueError("Profile executable changed during capture")
    if bench.executable_fingerprints(args.binary) != fingerprints:
        raise ValueError("Profile executable/library changed during capture")
    (root / "manifest.json").write_text(json.dumps({
        "precision": args.precision, "executable_and_library_sha256": fingerprints,
        "logical_nproma": 32, "requested_execution_columns": args.tile,
        "frozen_gpu_errors": frozen_errors,
        "binary_sha256": binary_hash, "gpu_host_cores": binding, "gpu_device_order": order,
        "topology": topology, "profile_iterations": bounds, "max_abs_errors": errors,
        "process_group_elapsed_seconds": elapsed,
        "warning": "NVTX/profiling-enabled attribution run, NOT a performance sample. "
                   "Existing coarse NVTX waits may perturb asynchronous overlap.",
    }, indent=2))
    write_report(root)


if __name__ == "__main__":
    main()
