#!/usr/bin/env python3
"""Compare GPU solver batch edges with an immutable same-precision GPU build."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import benchmark_tripleclouds_node as bench


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("baseline-build", "candidate-build", "config", "input", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--tiles", type=int, nargs="+", default=[2048, 2080, 8192])
    args = parser.parse_args()
    bench.benchmark_cases(True, args.tiles)
    with bench.netCDF4.Dataset(args.input) as ds:
        ncol = len(ds.dimensions["column"])
    if ncol <= 4096:
        raise ValueError("Use more than 4096 columns to exercise two full 2048 batches and a tail")
    if max(args.tiles) < ncol:
        raise ValueError("Include a tile at least as large as the input to exercise internal batch boundaries")
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    env = dict(os.environ, OMP_NUM_THREADS="1", ACC_DEVICE_TYPE="nvidia",
               ACC_DEVICE_NUM="0", ECRAD_ACC_RESIDENT_FIELDS="1")
    for key in ("ECRAD_BENCHMARK_BARRIER_DIR", "ECRAD_BENCHMARK_RANK", "ECRAD_BENCHMARK_SIZE"):
        env.pop(key, None)
    binaries = {
        f"{variant}-{precision}": build.resolve() / "bin" / f"ecrad_ifs_blocked_{precision}"
        for variant, build in (("baseline", args.baseline_build), ("candidate", args.candidate_build))
        for precision in ("dp", "sp")
    }
    fingerprints = {key: bench.executable_fingerprints(path) for key, path in binaries.items()}
    report = {"columns": ncol, "logical_nproma": 32, "input_sha256": bench.sha256(args.input),
              "fingerprints": fingerprints, "runs": [], "completed": False,
              "note": "Numerical validation only; no CPU or production performance claim."}
    config = root / "config.nam"
    bench.configure(args.config, config, 32, 3)
    for precision in ("dp", "sp"):
        reference = root / f"baseline-{precision}.nc"
        cases = [("baseline", max(args.tiles), reference)]
        cases += [("candidate", tile, root / f"candidate-{precision}-tile-{tile}.nc") for tile in args.tiles]
        for variant, tile, output in cases:
            label = f"{variant}-{precision}-tile-{tile}"
            env["ECRAD_FULL_BATCH_SIZE"] = str(tile // 32)
            log = root / f"{label}.log"
            with log.open("w") as stream:
                subprocess.run([str(binaries[f"{variant}-{precision}"]), str(config),
                                str(args.input.resolve()), str(output)], env=env,
                               stdout=stream, stderr=subprocess.STDOUT, check=True)
            if "Writing NetCDF file" not in log.read_text():
                raise ValueError(f"{label}: missing completion marker")
            errors = bench.compare(reference, [output])
            report["runs"].append({"case": label, "requested_execution_columns": tile,
                                   "max_active_execution_columns": min(tile, ncol),
                                   "max_abs_errors": errors})
            (root / "results.json").write_text(json.dumps(report, indent=2))
    after = {key: bench.executable_fingerprints(path) for key, path in binaries.items()}
    if after != fingerprints:
        raise ValueError("Validation executable/library changed")
    report["fingerprints_after"] = after
    report["completed"] = True
    (root / "results.json").write_text(json.dumps(report, indent=2))
    print(f"Passed {len(report['runs'])} DP/SP runs, including 2048-boundary tails")


if __name__ == "__main__":
    main()
