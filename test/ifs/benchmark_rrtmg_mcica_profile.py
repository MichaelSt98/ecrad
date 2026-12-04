"""Nsight Systems attribution for the McICA GPU bottleneck; not production timing.

Profiles one full-shard iteration set per GPU with four concurrent,
topology-bound profiler processes and exports per-rank kernel statistics.
Host elapsed times include profiler waits: use the manifests for attribution
only and full-node numbers from benchmark_rrtmg_mcica_node.sh for claims.

Requires a GPU build compiled with -DENABLE_NVTX=ON and nsys on PATH.

Configuration is by environment variables:

  ECRAD_BENCH_REFERENCE  Frozen reference directory from a baseline node run
                         (required: provides input shards and tile-0 outputs)
  ECRAD_GPU_PROFILE_BUILD NVTX-enabled GPU build directory (required)
  ECRAD_PROFILE_PRECISION sp or dp (default sp)
  ECRAD_PROFILE_OUT      Output directory (default: ./profile-<id>)
"""
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys

repo = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / "test/ifs"))
import benchmark_rrtmg_mcica_node as bench

precision = os.environ.get("ECRAD_PROFILE_PRECISION", "sp")
reference = Path(os.environ["ECRAD_BENCH_REFERENCE"])
binary = Path(os.environ["ECRAD_GPU_PROFILE_BUILD"],
              "bin", f"ecrad_ifs_blocked_{precision}")
root = Path(os.environ.get("ECRAD_PROFILE_OUT",
    f"profile-{os.environ.get('SLURM_JOB_ID', 'manual')}"))
root.mkdir(parents=True, exist_ok=False)

before = bench.fingerprints(binary)
cores = bench.physical_cores()
assert len(cores) == 128
binding, order, topology = bench.gpu_cores(cores)
config = root / "config.nam"
bench.configure(repo / "test/ifs/benchmark_gpu.nam", config, 32, 10)
wrapper = root / "profile-driver"
wrapper.write_text('#!/bin/bash\n'
                   'exec nsys profile --trace=cuda,openacc,nvtx,osrt --sample=none '
                   '--cpuctxsw=none --force-overwrite=true '
                   '--output="$ECRAD_PROFILE_DIR/rank-$ECRAD_BENCHMARK_RANK" '
                   + shlex.quote(str(binary)) + ' "$@"\n')
wrapper.chmod(0o700)
os.environ["ECRAD_PROFILE_DIR"] = str(root)
inputs = [reference / f"input-gpu-{rank}.nc" for rank in range(4)]
outputs = [root / f"output-{rank}.nc" for rank in range(4)]
logs = [root / f"rank-{rank}.log" for rank in range(4)]
times = bench.run_group(wrapper, config, inputs, outputs, logs, cores, binding,
                        256, 10)
errors = [bench.compare(reference / f"gpu-tile-0-p0-r{rank}.nc", [output])
          for rank, output in enumerate(outputs)]
for rank in range(4):
    subprocess.run(["nsys", "export", "--type", "sqlite", "--force-overwrite=true",
                    f"--output={root / f'rank-{rank}.sqlite'}",
                    str(root / f"rank-{rank}.nsys-rep")], check=True)
    with (root / f"stats-{rank}.csv").open("w") as stream:
        subprocess.run(["nsys", "stats",
                        "--report", "cuda_gpu_kern_sum,cuda_api_sum,nvtx_sum",
                        "--format", "csv", str(root / f"rank-{rank}.nsys-rep")],
                       stdout=stream, check=True)
assert before == bench.fingerprints(binary)
(root / "manifest.json").write_text(json.dumps({
    "warning": "Profiling attribution, not production timing; host elapsed includes waits.",
    "precision": precision,
    "fingerprints": before, "gpu_host_cores": binding, "gpu_order": order,
    "topology": topology,
    "logical_nproma": 32, "requested_execution_columns": 8192,
    "iterations_seconds": times, "saved_errors": errors}, indent=2))
