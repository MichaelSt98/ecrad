#!/usr/bin/env bash
#SBATCH --job-name=ecrad-private-ecckd-optics
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --gpus-per-task=1
#SBATCH --mem=16G
#SBATCH --time=00:20:00
#SBATCH --qos=dg
#SBATCH --output=/perm/nams/ecrad-convergence-work/results/private-ecckd-optics-%j.log
set -euo pipefail
build=${1:?pass the private NVHPC build directory}
reference=${2:?pass the isolated 30320713 results directory}
results=${3:?pass a results parent directory}
src=$(git rev-parse --show-toplevel)
out="$results/private-ecckd-optics-$SLURM_JOB_ID"
mkdir "$out"
module load prgenv/nvidia nvidia/24.5 netcdf4 cmake/3.28.3 python3
nvidia-smi > "$out/device.txt"
nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'NVIDIA A100'
nvfortran --version > "$out/compiler.txt"
git -C "$src" rev-parse HEAD > "$out/revision.txt"
git -C "$src" status --short --untracked-files=no > "$out/status.txt"
git -C "$src" ls-files --others --exclude-standard > "$out/untracked.txt"
if [[ -s "$out/status.txt" ]]; then
  echo 'The private source worktree must be clean for this audit' >&2
  exit 1
fi
sha256sum "$src"/accelerator/openacc/radiation/radiation_ecckd_{mapping_acc,optics_acc,sw_acc,sw_host_acc,tables_acc}.F90 \
  "$src"/test/ifs/private_ecckd_{optics,sw_host}.F90 "$src/test/ifs/private_ecckd_sw_snapshot.py" \
  "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" \
  "$src/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc" \
  "$build"/openacc.sp/ecrad_acc_ecckd_{optics,sw_host}_sp \
  "$build"/openacc.dp/ecrad_acc_ecckd_{optics,sw_host}_dp > "$out/input-hashes.txt"
python3 "$src/test/ifs/private_ecckd_sw_snapshot.py" --self-test > "$out/snapshot-controls.txt"
ctest --test-dir "$build" --output-on-failure -R '^ecrad_acc_ecckd_(optics_controls|sw_reject-)' \
  > "$out/guard-tests.txt" 2>&1
export OMP_NUM_THREADS=1 NVCOMPILER_ACC_NOTIFY=1 ACC_DEVICE_TYPE=nvidia
for p in sp dp; do
  ( cd "$reference" && sha256sum -c "$p/candidate/present/capture-hashes.txt" ) > "$out/$p-reference-hashes.txt"
  mkdir "$out/$p"
  (
    cd "$out/$p"
    "$build/openacc.$p/ecrad_acc_ecckd_optics_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" \
      "$src/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc" > optics.log 2>&1
    "$build/openacc.$p/ecrad_acc_ecckd_sw_host_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" > sw.log 2>&1
    grep -q 'PASS active-only comparison and corrupt controls' optics.log
    grep -q 'PASS private ecCKD SW host interface' sw.log
    test "$(grep -c 'launch CUDA kernel.*calc_optical_depth_acc' optics.log)" -eq 4
    test "$(grep -c 'launch CUDA kernel.*calc_optical_depth_acc' sw.log)" -eq 12
    test "$(grep -c 'launch CUDA kernel.*gas_optics_sw_acc' sw.log)" -eq 12
    test "$(grep -c 'launch CUDA kernel.*calc_incoming_sw_acc' sw.log)" -eq 6
    for mode in 1 2; do
      python3 "$src/test/ifs/private_ecckd_sw_snapshot.py" --precision "$p" \
        --reference "$reference/$p/candidate/present/capture-$mode.bin" \
        --candidate "sw-host-scale$mode.bin" > "snapshot-$mode.txt"
    done
    sha256sum capture-*.bin sw-host-scale*.bin > output-hashes.txt
  )
done
echo "PASS private ecCKD gas-optics A100 SP/DP: $out"
