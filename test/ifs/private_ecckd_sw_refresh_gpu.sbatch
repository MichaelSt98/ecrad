#!/usr/bin/env bash
#SBATCH --job-name=ecrad-ecckd-refresh-stack
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --gpus-per-task=1
#SBATCH --mem=16G
#SBATCH --time=00:20:00
#SBATCH --qos=dg
#SBATCH --output=/perm/nams/ecrad-convergence-work/results/ecckd-refresh-stack-%j.log
set -euo pipefail
build=${1:?pass the clean combined build directory}
reference=${2:?pass the isolated 30320713 results directory}
results=${3:?pass a results parent directory}
src=$(git rev-parse --show-toplevel)
out="$results/ecckd-refresh-stack-$SLURM_JOB_ID"
mkdir "$out"
module load prgenv/nvidia nvidia/24.5 netcdf4 cmake/3.28.3 ninja/1.11.1 python3
nvidia-smi > "$out/device.txt"
nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'NVIDIA A100'
nvfortran --version > "$out/compiler.txt"
git -C "$src" rev-parse HEAD > "$out/revision.txt"
git -C "$src" status --short --untracked-files=no > "$out/tracked-status.txt"
git -C "$src" ls-files --others --exclude-standard > "$out/untracked.txt"
test ! -s "$out/tracked-status.txt"
cmp "$out/revision.txt" "$build/provenance/revision.txt"
git -C "$src" merge-base --is-ancestor 00af56231e441bcb1f1c0787dad71c489cad26aa HEAD
( cd "$src" && sha256sum -c "$build/provenance/source.sha256" ) > "$out/source-check.txt"
for manifest in objects executables runtime-libraries ecbuild toolchain; do
  sha256sum -c "$build/provenance/$manifest.sha256" > "$out/$manifest-check.txt"
done
grep -q 'CLEAN_COMPILE_COMMANDS_PASSED' "$build/provenance/compile-check.txt"
python3 "$src/test/ifs/private_ecckd_sw_snapshot.py" --self-test > "$out/snapshot-controls.txt"
export OMP_NUM_THREADS=1 NVCOMPILER_ACC_NOTIFY=1 ACC_DEVICE_TYPE=nvidia
ctest --test-dir "$build" --output-on-failure -V -R '^ecrad_acc_tripleclouds_regions_' \
  > "$out/regions-ctest.log" 2>&1
ctest --test-dir "$build" --output-on-failure -V -R '^ecrad_acc_ecckd_tables_' \
  > "$out/tables-ctest.log" 2>&1
ctest --test-dir "$build" --output-on-failure -V \
  -R '^ecrad_acc_(ecckd_(optics_controls|sw_reject-|sw_refresh_controls|sw_units_controls|sw_units_no_gpu)|gas_(assert_units|abort_))' \
  > "$out/guards-ctest.log" 2>&1
for p in sp dp; do
  ( cd "$reference" && sha256sum -c "$p/candidate/present/capture-hashes.txt" ) > "$out/$p-reference-hashes.txt"
  mkdir "$out/$p"
  (
    cd "$out/$p"
    "$build/openacc.$p/ecrad_acc_ecckd_optics_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" \
      "$src/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc" > optics.log 2>&1
    "$build/openacc.$p/ecrad_acc_ecckd_sw_host_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" > sw-host.log 2>&1
    "$build/openacc.$p/ecrad_acc_ecckd_sw_refresh_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" > refresh.log 2>&1
    "$build/openacc.$p/ecrad_acc_ecckd_sw_units_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" > units.log 2>&1
    grep -q 'PASS active-only comparison and corrupt controls' optics.log
    grep -q 'PASS private ecCKD SW host interface' sw-host.log
    grep -q 'PASS independent ecCKD SW input refresh' refresh.log
    grep -q 'PASS private ecCKD mixed gas units and orderings' units.log
    test "$(grep -c 'launch CUDA kernel.*calc_optical_depth_acc' optics.log)" -eq 4
    test "$(grep -c 'launch CUDA kernel.*calc_optical_depth_acc' sw-host.log)" -eq 12
    test "$(grep -c 'launch CUDA kernel.*gas_optics_sw_acc' sw-host.log)" -eq 12
    test "$(grep -c 'launch CUDA kernel.*calc_incoming_sw_acc' sw-host.log)" -eq 6
    test "$(grep -c 'launch CUDA kernel.*calc_optical_depth_acc' refresh.log)" -eq 20
    test "$(grep -c 'launch CUDA kernel.*gas_optics_sw_acc' refresh.log)" -eq 20
    test "$(grep -c 'launch CUDA kernel.*calc_incoming_sw_acc' refresh.log)" -eq 18
    test "$(grep -c 'launch CUDA kernel.*calc_optical_depth_acc' units.log)" -eq 24
    test "$(grep -c 'launch CUDA kernel.*gas_optics_sw_acc' units.log)" -eq 24
    test "$(grep -c 'launch CUDA kernel.*calc_incoming_sw_acc' units.log)" -eq 12
    test "$(grep -c 'PASS equivalent representation/order' units.log)" -eq 9
    test "$(grep -c 'PASS exact first/last/first order' units.log)" -eq 6
    grep -q 'PASS normalized/mixed/normalized A-B-A' units.log
    grep -q 'PASS physically different water negative' units.log
    for kind in temperature water pressure scaling solar; do
      test "$(grep -c "REFRESH_PASS $kind " refresh.log)" -eq 3
      grep -q "STALE_REJECTED $kind " refresh.log
    done
    grep -q 'STALE_REJECTED cycle multiplier' refresh.log
    test "$(grep -c 'CYCLE_PASS ' refresh.log)" -eq 3
    grep -q 'PASS absent incoming SW with nonzero cycle and missing amplitude' refresh.log
    grep -q 'PASS present and absent incoming SW with nonzero cycle and synthetic amplitude' refresh.log
    if "$build/openacc.$p/ecrad_acc_ecckd_sw_refresh_$p" \
      "$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" missing-present > missing-cycle.log 2>&1; then
      echo 'Present incoming SW without solar amplitude unexpectedly succeeded' >&2
      exit 1
    fi
    grep -q 'no information present on solar cycle' missing-cycle.log
    grep -q 'launch CUDA kernel.*calc_optical_depth_acc' missing-cycle.log
    grep -q 'launch CUDA kernel.*gas_optics_sw_acc' missing-cycle.log
    if grep -q 'launch CUDA kernel.*calc_incoming_sw_acc' missing-cycle.log; then
      echo 'Missing-amplitude case launched the solar kernel' >&2
      exit 1
    fi
    for mode in 1 2; do
      python3 "$src/test/ifs/private_ecckd_sw_snapshot.py" --precision "$p" \
        --reference "$reference/$p/candidate/present/capture-$mode.bin" \
        --candidate "sw-host-scale$mode.bin" > "snapshot-$mode.txt"
    done
    sha256sum capture-*.bin sw-host-scale*.bin > output-hashes.txt
  )
done
echo "PASS combined ecCKD region/table/gas refresh A100 SP/DP: $out"
