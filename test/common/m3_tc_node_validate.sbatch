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
# base (c669b7c), both runs validated against the frozen SP reference
# (ecckd-tc-sp-node-34296645): the runner reuses the frozen CPU cases and
# requires the candidate GPU outputs to reproduce the frozen GPU outputs
# (TC is deterministic), so timings are valid equal-work comparisons.
# Reference: SP 45.2 ms full shard (recorded campaign).  A compute-sanitizer
# memcheck pass covers one resident-tile case of the extracted kernels.
#
# Submit from the worktree root:  ecsbatch test/common/m3_tc_node_validate.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M PYTHONDONTWRITEBYTECODE=1
root=${SLURM_SUBMIT_DIR:?}
base=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint-base
frozen=/perm/nams/opt/opencode-v2/ecckd-tc-sp-node-34296645
input=/perm/nams/ecrad-cpu-gpu-runtime/build/perf-sp/input-full.nc
mkdir -p "$root/m3-tc-node"; cd "$root/m3-tc-node"
ln -sfn "$root/data" data
echo "== GPU: $(nvidia-smi --query-gpu=name --format=csv,noheader | sort -u | head -1)"

for tree in base m2; do
  build=$base/build-tc-node-sp; [ "$tree" = m2 ] && build=$root/build-tc-node-sp
  echo "== TC node benchmark ($tree, SP, gpu-only vs frozen reference)"
  python3 "$root/test/benchmark_tripleclouds_node.py" \
    --gpu "$build/bin/ecrad_ifs_blocked_sp" \
    --config "$frozen/gpu-nproma-32.nam" \
    --input "$input" \
    --output "$root/m3-tc-node/${tree}-$SLURM_JOB_ID" \
    --gpu-only --gpu-reference "$frozen" \
    --precision sp --gpus 4 --cores 128
done

echo "== compute-sanitizer memcheck over one resident-tile case (M2 tree)"
compute-sanitizer --tool memcheck --error-exitcode 9 \
  "$root/build-tc-node-sp/bin/ecrad_ifs_blocked_sp" \
  "$frozen/gpu-nproma-32-tile-1024-resident.nam" "$frozen/input-gpu-0.nc" \
  "sanitizer-$SLURM_JOB_ID.nc" > "sanitizer-$SLURM_JOB_ID.log" 2>&1 \
  && echo "   sanitizer: CLEAN" || { echo "   sanitizer: ERRORS"; tail -20 "sanitizer-$SLURM_JOB_ID.log"; exit 1; }

echo "== Per-case medians"
python3 - <<'EOF'
import json, glob
for tree in ("base", "m2"):
    for p in sorted(glob.glob(f"{tree}-*/results.json")):
        r = json.load(open(p))
        for case, res in sorted(r.get("cases", {}).items()):
            for key in ("median_ms", "median_s", "median"):
                if isinstance(res, dict) and key in res:
                    print(f"  {tree} {case}: {res[key]} ({key})")
                    break
        else:
            continue
EOF
echo "== DONE"
