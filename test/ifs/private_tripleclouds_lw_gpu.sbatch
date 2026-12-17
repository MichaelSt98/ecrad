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
src=${1:?source worktree}
build=${2:?private build directory}
reference=${3:?tc-lw-refresh-30265571 directory}
results=${4:?isolated results directory}
manifest=${5:?pre-submission manifest}
manifest_sha=${6:?manifest SHA256}
helper_sha=${7:?manifest helper SHA256}
revision=${8:?full source commit}
src=$(realpath "$src")
build=$(realpath "$build")
results=$(realpath "$results")
case "$(realpath "$PWD")/" in "$src/"*|"$build/"*)
  echo 'Submit from outside the source and build trees' >&2; exit 1;;
esac
out="$results/private-tc-lw-$SLURM_JOB_ID"
mkdir "$out"
module load prgenv/nvidia nvidia/24.5 netcdf4 cmake/3.28.3 python3
helper="$src/test/ifs/private_tc_lw_manifest.py"
check_integrity() {
  # Bash suppresses errexit inside a function used by `if !` in finish().
  # Return explicitly so a failed helper hash can never reach the helper.
  printf '%s  %s\n' "$helper_sha" "$helper" | sha256sum -c - || return 1
  python3 "$helper" verify --source "$src" --build "$build" --revision "$revision" \
    --manifest "$manifest" --digest "$manifest_sha"
}
finish() {
  local code=$?
  trap - EXIT
  if ! check_integrity > "$out/integrity-after.log" 2>&1; then
    echo "Source/build changed or integrity check failed; see $out/integrity-after.log" >&2
    code=1
  fi
  if [[ $code -eq 0 ]]; then echo "PASS private Tripleclouds LW recurrence A100 SP/DP: $out"; fi
  exit "$code"
}
trap finish EXIT
check_integrity > "$out/integrity-before.log" 2>&1
nvidia-smi > "$out/device.txt"
nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'NVIDIA A100'
nvfortran --version > "$out/compiler.txt"
git -C "$src" rev-parse HEAD > "$out/revision.txt"
git -C "$src" status --porcelain > "$out/status.txt"
sha256sum "$src/accelerator/openacc/radiation/radiation_tripleclouds_lw_acc.F90" \
  "$src/test/ifs/private_tripleclouds_lw.F90" "$src/test/ifs/private_tripleclouds_lw_snapshot.py" \
  "$build/openacc.sp/ecrad_acc_tripleclouds_lw_sp" \
  "$build/openacc.dp/ecrad_acc_tripleclouds_lw_dp" > "$out/inputs.sha256"
PYTHONDONTWRITEBYTECODE=1 python3 "$src/test/ifs/test_private_tc_lw_manifest.py" > "$out/manifest-controls.log" 2>&1
PYTHONDONTWRITEBYTECODE=1 python3 "$src/test/ifs/test_private_tc_lw_runner.py" > "$out/runner-controls.log" 2>&1
PYTHONDONTWRITEBYTECODE=1 python3 "$src/test/ifs/test_private_tc_lw_submit.py" > "$out/submit-controls.log" 2>&1
PYTHONDONTWRITEBYTECODE=1 python3 "$src/test/ifs/test_private_tc_lw_no_device.py" > "$out/no-device-controls.log" 2>&1
export OMP_NUM_THREADS=1 NVCOMPILER_ACC_NOTIFY=1 ACC_DEVICE_TYPE=nvidia
for p in sp dp; do
  mkdir "$out/$p"
  (
    cd "$out/$p"
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$build/openacc.$p/ecrad_acc_tripleclouds_lw_$p" controls > cpu-controls.log 2>&1
    grep -q LW_CONTROLS_PASSED cpu-controls.log
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= cmake "-DTEST_EXEC=$build/openacc.$p/ecrad_acc_tripleclouds_lw_$p" \
      "-DOUT_PREFIX=$PWD/no-device" \
      -P "$src/test/ifs/private_tripleclouds_lw_no_device.cmake" > no-device.log 2>&1
    env ACC_DEVICE_TYPE=nvidia CUDA_VISIBLE_DEVICES= cmake "-DTEST_EXEC=$build/openacc.$p/ecrad_acc_tripleclouds_lw_$p" \
      "-DOUT_PREFIX=$PWD/no-visible-nvidia" \
      -P "$src/test/ifs/private_tripleclouds_lw_no_device.cmake" > no-visible-nvidia.log 2>&1
    "$build/openacc.$p/ecrad_acc_tripleclouds_lw_$p" > test.log 2>&1
    grep -q 'PASS private LW recurrence and stale controls' test.log
    test "$(grep -c 'LW_METRIC pass=' test.log)" -eq 6
    test "$(grep -c 'launch CUDA kernel.*tripleclouds_adding_up_lw_acc' test.log)" -eq 10
    test "$(grep -c 'launch CUDA kernel.*tripleclouds_sweep_down_lw_acc' test.log)" -eq 560
    python3 "$src/test/ifs/private_tripleclouds_lw_snapshot.py" --precision "$p" \
      --reference "$reference/$p-donor/device-snapshot.bin" --candidate device-snapshot.bin > snapshot.log
    sha256sum device-snapshot.bin > output.sha256
  )
done
