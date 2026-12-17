#!/usr/bin/env bash
#SBATCH --job-name=ecrad-private-tc-lw
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --gpus-per-task=1
#SBATCH --mem=16G
#SBATCH --time=00:20:00
#SBATCH --qos=dg
#SBATCH --output=/perm/nams/ecrad-convergence-work/results/private-tc-lw-%j.log
set -euo pipefail
build=${1:?private build directory}
reference=${2:?tc-lw-refresh-30265571 directory}
results=${3:?results parent directory}
src=$(git rev-parse --show-toplevel)
out="$results/private-tc-lw-$SLURM_JOB_ID"
mkdir "$out"
module load prgenv/nvidia nvidia/24.5 netcdf4 cmake/3.28.3 python3
nvidia-smi > "$out/device.txt"
nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'NVIDIA A100'
nvfortran --version > "$out/compiler.txt"
git -C "$src" rev-parse HEAD > "$out/revision.txt"
git -C "$src" status --porcelain > "$out/status.txt"
if [[ -s "$out/status.txt" ]]; then
  echo "Source worktree is not clean; see $out/status.txt" >&2
  exit 1
fi
sha256sum "$src/accelerator/openacc/radiation/radiation_tripleclouds_lw_acc.F90" \
  "$src/test/ifs/private_tripleclouds_lw.F90" "$src/test/ifs/private_tripleclouds_lw_snapshot.py" \
  "$build/openacc.sp/ecrad_acc_tripleclouds_lw_sp" \
  "$build/openacc.dp/ecrad_acc_tripleclouds_lw_dp" > "$out/inputs.sha256"
ctest --test-dir "$build" --output-on-failure -R '^ecrad_acc_tripleclouds_lw_(controls|no_device)_' > "$out/controls.log" 2>&1
export OMP_NUM_THREADS=1 NVCOMPILER_ACC_NOTIFY=1 ACC_DEVICE_TYPE=nvidia
for p in sp dp; do
  mkdir "$out/$p"
  (
    cd "$out/$p"
    "$build/openacc.$p/ecrad_acc_tripleclouds_lw_$p" > test.log 2>&1
    grep -q 'PASS private LW recurrence and stale controls' test.log
    test "$(grep -c 'launch CUDA kernel.*tripleclouds_adding_up_lw_acc' test.log)" -eq 4
    test "$(grep -c 'launch CUDA kernel.*tripleclouds_sweep_down_lw_acc' test.log)" -eq 224
    python3 "$src/test/ifs/private_tripleclouds_lw_snapshot.py" --precision "$p" \
      --reference "$reference/$p-donor/device-snapshot.bin" --candidate device-snapshot.bin > snapshot.log
    sha256sum device-snapshot.bin > output.sha256
  )
done
echo "PASS private Tripleclouds LW recurrence A100 SP/DP: $out"
