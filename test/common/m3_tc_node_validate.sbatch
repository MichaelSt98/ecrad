#!/usr/bin/env bash
#SBATCH --job-name=ecrad-m3-tc-node
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=4
#SBATCH --mem=0
#SBATCH --time=01:00:00
#SBATCH --output=m3-tc-node/job-%j.log
# M3 gate: full-node Tripleclouds benchmark of the maintenance branch vs its
# base (c669b7c), SP, following the recorded protocol of
# ECCKD_TRIPLECLOUDS_GPU_PORT.md section "Fresh full-node milestone":
#   - the four default benchmark_gpu cases (logical NPROMA 32/1024, with and
#     without resident tiles),
#   - the full-shard case (requested tile 8192, 4240 active columns per GPU),
#     which is the case behind the recorded SP 45.224 ms / DP 59.217 ms
#     reference (milestone 34350429 at a40f59a, retained under
#     /perm/nams/opt/opencode-v2/ecckd-tc-device-flags-milestone-34350429-sp).
# Every GPU output is checked bit-identical against the frozen SP reference
# run ecckd-tc-sp-node-34296645 (source 7a21499; the runner records the
# comparison, this script enforces it) and the full-shard outputs against the
# retained milestone outputs.  TC is deterministic and the input fingerprint
# matches, so bit-identical outputs make the timings equal-work comparisons.
# A compute-sanitizer memcheck pass covers one resident-tile case of the
# extracted kernels.
#
# Submit from the worktree root:  ecsbatch test/common/m3_tc_node_validate.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M PYTHONDONTWRITEBYTECODE=1
root=${SLURM_SUBMIT_DIR:?}
base_tree=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint-base
frozen=/perm/nams/opt/opencode-v2/ecckd-tc-sp-node-34296645
milestone=/perm/nams/opt/opencode-v2/ecckd-tc-device-flags-milestone-34350429-sp
input=/perm/nams/ecrad-cpu-gpu-runtime/build/perf-sp/input-full.nc
mkdir -p "$root/m3-tc-node"; cd "$root/m3-tc-node"
echo "== GPU: $(nvidia-smi --query-gpu=name --format=csv,noheader | sort -u | head -1)"

for tree in base m2; do
  build=$base_tree/build-tc-node-sp; [ "$tree" = m2 ] && build=$root/build-tc-node-sp
  echo "== TC node benchmark, default cases ($tree, SP, vs frozen reference)"
  python3 "$root/test/benchmark_tripleclouds_node.py" \
    --gpu "$build/bin/ecrad_ifs_blocked_sp" \
    --config "$frozen/gpu-nproma-32.nam" \
    --input "$input" \
    --output "$root/m3-tc-node/${tree}-$SLURM_JOB_ID" \
    --gpu-only --gpu-reference "$frozen" \
    --precision sp --gpus 4 --cores 128
  echo "== TC node benchmark, full-shard tile 8192 ($tree, SP)"
  python3 "$root/test/benchmark_tripleclouds_node.py" \
    --gpu "$build/bin/ecrad_ifs_blocked_sp" \
    --config "$frozen/gpu-nproma-32.nam" \
    --input "$input" \
    --output "$root/m3-tc-node/${tree}-tile8192-$SLURM_JOB_ID" \
    --gpu-only --gpu-reference "$frozen" --tiles 8192 \
    --precision sp --gpus 4 --cores 128
done

echo "== Bit-identity checks against frozen and retained milestone outputs"
PYTHONPATH=$root/test python3 - "$root" "$milestone" "$SLURM_JOB_ID" <<'EOF'
import sys
from benchmark_tripleclouds_node import compare
root, milestone, job = sys.argv[1], sys.argv[2], sys.argv[3]

def check_zero(errors, what):
    bad = {var: val for var, val in errors.items() if val != 0.0}
    if bad:
        raise SystemExit(f"NONZERO {what}: {bad}")
    print(f"   exact: {what}")

# Frozen SP reference (7a21499): every case, both trees, all ranks/repeats.
import json, glob
for path in sorted(glob.glob(f"{root}/m3-tc-node/*-{job}/results.json")):
    tree = path.split("/")[-1].split("-")[0]
    for label, case in json.load(open(path))["cases"].items():
        for gi, group in enumerate(case["groups"]):
            for rank, errs in enumerate(group.get("frozen_gpu_errors", [])):
                check_zero(errs, f"{tree} {label} g{gi} r{rank} vs frozen")

# Retained full-shard milestone (a40f59a): tile-8192 rank outputs, both trees.
label = "gpu-nproma-32-tile-8192-resident"
outs = {}
for tree in ("base", "m2"):
    outs[tree] = [f"{root}/m3-tc-node/{tree}-tile8192-{job}/{label}-p0-r{r}.nc" for r in range(4)]
    for r, cand in enumerate(outs[tree]):
        check_zero(compare(f"{milestone}/{label}-p0-r{r}.nc", [cand]),
                   f"{tree} {label} r{r} vs milestone")
check_zero(compare(outs["base"][0], [outs["m2"][0]]), "m2 vs base (tile-8192 r0)")
EOF

echo "== compute-sanitizer memcheck over one resident-tile case (M2 tree)"
compute-sanitizer --tool memcheck --error-exitcode 9 \
  "$root/build-tc-node-sp/bin/ecrad_ifs_blocked_sp" \
  "$frozen/gpu-nproma-32-tile-1024-resident.nam" "$frozen/input-gpu-0.nc" \
  "sanitizer-$SLURM_JOB_ID.nc" > "sanitizer-$SLURM_JOB_ID.log" 2>&1 \
  && echo "   sanitizer: CLEAN" || { echo "   sanitizer: ERRORS"; tail -20 "sanitizer-$SLURM_JOB_ID.log"; exit 1; }

echo "== Gate: per-case medians and m2/base ratios (tolerance 0.5%)"
PYTHONPATH=$root/test python3 - "$root" "$SLURM_JOB_ID" "$frozen" "$milestone" <<'EOF'
import json, statistics, sys
root, job, frozen, milestone = sys.argv[1:5]
trees = {}
for tree in ("base", "m2"):
    cases = {}
    for suffix in ("", "-tile8192"):
        r = json.load(open(f"{root}/m3-tc-node/{tree}{suffix}-{job}/results.json"))
        for label, case in r["cases"].items():
            cases[label] = case
    trees[tree] = cases
fr = json.load(open(f"{frozen}/results.json"))
ms = json.load(open(f"{milestone}/results.json"))
summary = {"job": job, "cases": {}}
fail = False
for label in sorted(trees["m2"]):
    b = trees["base"][label]["median_seconds"]
    m = trees["m2"][label]["median_seconds"]
    ratio = m / b
    fr_med = fr["cases"].get(label, {}).get("median_seconds")
    ms_med = ms["cases"].get(label, {}).get("median_seconds")
    print(f"  {label}:")
    print(f"    base {b*1e3:.3f} ms   m2 {m*1e3:.3f} ms   ratio {ratio:.4f}"
          + ("  PASS" if ratio <= 1.005 else "  FAIL (>0.5%)"))
    if fr_med: print(f"    frozen(7a21499) {fr_med*1e3:.3f} ms")
    if ms_med:  print(f"    milestone(a40f59a) {ms_med*1e3:.3f} ms")
    summary["cases"][label] = {"base_s": b, "m2_s": m, "ratio": ratio,
                               "frozen_s": fr_med, "milestone_s": ms_med}
    fail |= ratio > 1.005
with open(f"{root}/m3-tc-node/gate-{job}-summary.json", "w") as fh:
    json.dump(summary, fh, indent=2)
if fail:
    raise SystemExit("GATE FAILED: resolved slowdown")
print("   gate: PASS (no case above 1.005)")
EOF
echo "== DONE"
