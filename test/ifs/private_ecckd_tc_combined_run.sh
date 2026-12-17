#!/usr/bin/env bash
# Direct component tests keep the frozen build tree read-only. This is not a
# full radiation or coupled driver. Device mode is tied to the reviewed gas
# parent; a future parent requires a fresh transplant and audit.
set -euo pipefail
mode=${1:?host or device}
src=$(realpath "${2:?source worktree}")
build=$(realpath "${3:?combined build}")
out=$(realpath "${4:?existing empty result directory}")
provenance=$(realpath "${5:?prepared provenance directory}")
revision=${6:?source commit}
manifest_sha=${7:?source/build manifest SHA256}
helper_sha=${8:?manifest helper SHA256}
external_sha=${9:?external manifest SHA256}
final_gas=${10:?reviewed final gas commit or DRAFT for host}
gas_reference=${11:?gas snapshot reference}
lw_reference=${12:?LW donor snapshot reference}
build_revision=${13:?commit checked out during the clean build}
case "$mode" in host|device) ;; *) echo 'Unknown mode' >&2; exit 1;; esac
case "$out/" in "$src/"*|"$build/"*|"$provenance/"*) echo 'Result directory must be isolated' >&2; exit 1;; esac
test -z "$(find "$out" -mindepth 1 -maxdepth 1 -print -quit)"
helper="$src/test/ifs/private_tc_lw_manifest.py"
check_integrity() {
  printf '%s  %s\n' "$helper_sha" "$helper" | sha256sum -c - || return 1
  printf '%s  %s\n' "$external_sha" "$provenance/external.sha256" | sha256sum -c - || return 1
  sha256sum -c "$provenance/external.sha256" || return 1
  python3 "$helper" verify --source "$src" --build "$build" --revision "$revision" \
    --manifest "$provenance/manifest.json" --digest "$manifest_sha" || return 1
}
finish() {
  local code=$?
  trap - EXIT
  if ! check_integrity > "$out/integrity-after.log" 2>&1; then code=1; fi
  if [[ $code -eq 0 ]]; then echo "PASS combined $mode controls: $out"; fi
  exit "$code"
}
trap finish EXIT
check_integrity > "$out/integrity-before.log" 2>&1
if [[ $mode == device ]]; then
  if [[ $final_gas != bccecc7e2a30509bebdc8fff87c4f36c7fcc3e70 || $final_gas == "$revision" ]]; then
    echo 'Pass the exact reviewed gas-parent commit' >&2; exit 1
  fi
  if [[ $build_revision != "$revision" || $(cat "$provenance/build-source-revision.txt") != "$revision" ]]; then
    echo 'Device audit requires a clean build from this exact source commit' >&2; exit 1
  fi
  git -C "$src" merge-base --is-ancestor "$final_gas" "$revision"
  gas_reference=$(realpath "$gas_reference")
  lw_reference=$(realpath "$lw_reference")
  nvidia-smi > "$out/device.txt"
  nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'NVIDIA A100'
fi
export OMP_NUM_THREADS=1 NVCOMPILER_ACC_NOTIFY=1
sw="$src/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc"
lw="$src/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc"
tables_sw="$src/data/ecckd-1.0_sw_climate_rgb-32b_ckd-definition.nc"
for test in manifest runner submit no_device; do
  PYTHONDONTWRITEBYTECODE=1 python3 "$src/test/ifs/test_private_tc_lw_$test.py" > "$out/synthetic-$test.log" 2>&1
done
PYTHONDONTWRITEBYTECODE=1 python3 "$src/test/ifs/test_private_ecckd_tc_build_check.py" > "$out/synthetic-build-check.log" 2>&1
python3 "$src/test/ifs/private_ecckd_sw_snapshot.py" --self-test > "$out/gas-snapshot-controls.log"
for p in sp dp; do
  mkdir "$out/$p" "$out/$p/lw-host"
  bindir="$build/openacc.$p"
  (
    cd "$out/$p"
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_ecckd_optics_$p" controls > optics-controls.log 2>&1
    grep -q OPTICS_CPU_CONTROLS_PASSED optics-controls.log
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_ecckd_sw_refresh_$p" controls > refresh-controls.log 2>&1
    grep -q REFRESH_CPU_CONTROLS_PASSED refresh-controls.log
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_ecckd_sw_units_$p" controls > units-controls.log 2>&1
    grep -q UNITS_CPU_CONTROLS_PASSED units-controls.log
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= cmake "-DTEST_EXEC=$bindir/ecrad_acc_ecckd_sw_units_$p" \
      "-DSW_FILE=$sw" -P "$src/test/ifs/private_ecckd_sw_units_no_gpu.cmake" > units-no-gpu.log 2>&1
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_gas_assert_units_$p" > gas-assert-units.log 2>&1
    for gas_mode in all_units all_scale single_units single_scale; do
      env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= cmake "-DPROGRAM=$bindir/ecrad_acc_gas_assert_units_$p" \
        "-DMODE=$gas_mode" -P "$src/test/gas/check_abort.cmake" > "gas-abort-$gas_mode.log" 2>&1
    done
    for guard in reject-mixed-sw reject-mixed-lw reject-lw reject-disabled-sw reject-no-gpu reject-no-visible-nvidia; do
      expected='Private ecCKD SW component requires SW-only and both ecCKD selectors'
      device=host
      if [[ $guard == reject-no-gpu || $guard == reject-no-visible-nvidia ]]; then
        expected='Private ecCKD SW component requires an active NVIDIA device'
      fi
      if [[ $guard == reject-no-visible-nvidia ]]; then device=nvidia; fi
      env ACC_DEVICE_TYPE="$device" CUDA_VISIBLE_DEVICES= cmake "-DTEST_EXEC=$bindir/ecrad_acc_ecckd_sw_host_$p" \
        "-DSW_FILE=$sw" "-DTEST_MODE=${guard/reject-no-visible-nvidia/reject-no-gpu}" "-DEXPECTED=$expected" \
        -P "$src/test/ifs/private_ecckd_sw_guard.cmake" > "gas-$guard.log" 2>&1
    done
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= python3 "$src/test/ifs/private_ecckd_tables_check.py" \
      host-negative "$p" "$bindir/ecrad_acc_ecckd_tables_$p" "$lw" "$tables_sw" "$(command -v ncdump)" "$PWD/tables-host-negative.log" \
      > tables-host-negative-check.log 2>&1
    python3 "$src/test/ifs/private_ecckd_tables_metrics.py" --self-test > tables-validator-controls.log 2>&1
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_ecckd_tables_$p" "$lw" "$tables_sw" metrics-self-test > tables-controls.log 2>&1
    grep -q TABLE_CPU_CONTROLS_PASSED tables-controls.log
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= cmake "-DTEST_EXEC=$bindir/ecrad_acc_ecckd_tables_$p" \
      "-DLW_FILE=$lw" "-DSW_FILE=$tables_sw" -P "$src/test/ifs/private_ecckd_tables_missing_cycle.cmake" > tables-missing-cycle.log 2>&1
    env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_tripleclouds_lw_$p" controls > lw-controls.log 2>&1
    grep -q LW_CONTROLS_PASSED lw-controls.log
    for kind in host nvidia; do
      env ACC_DEVICE_TYPE="$kind" CUDA_VISIBLE_DEVICES= cmake "-DTEST_EXEC=$bindir/ecrad_acc_tripleclouds_lw_$p" \
        "-DOUT_PREFIX=$PWD/lw-no-device-$kind" -P "$src/test/ifs/private_tripleclouds_lw_no_device.cmake" > "lw-no-device-$kind.log" 2>&1
    done
    ( cd lw-host && env ACC_DEVICE_TYPE=host CUDA_VISIBLE_DEVICES= "$bindir/ecrad_acc_tripleclouds_lw_$p" host-fixture > test.log 2>&1 )
    grep -q 'PASS host LW fixture without device stale controls' lw-host/test.log
    if [[ $mode == device ]]; then
      export ACC_DEVICE_TYPE=nvidia
      mkdir regions lw-device
      ( cd regions && bash "$src/test/ifs/private_tripleclouds_regions_check.sh" "$bindir/ecrad_acc_tripleclouds_regions_$p" pass > base.log 2>&1 )
      for control in pass stale-region stale-mask region-padding scale-padding mask-padding top-padding nonfinite; do
        ( cd regions && bash "$src/test/ifs/private_tripleclouds_regions_check.sh" "$bindir/ecrad_acc_tripleclouds_regions_aba_$p" "$control" > "$control.log" 2>&1 )
      done
      python3 "$src/test/ifs/private_ecckd_tables_check.py" device "$p" "$bindir/ecrad_acc_ecckd_tables_$p" \
        "$lw" "$tables_sw" "$(command -v ncdump)" "$PWD/tables-device.log" > tables-device-check.log 2>&1
      ( cd "$gas_reference" && sha256sum -c "$p/candidate/present/capture-hashes.txt" ) > gas-reference-hashes.log
      "$bindir/ecrad_acc_ecckd_optics_$p" "$sw" "$lw" > optics.log 2>&1
      "$bindir/ecrad_acc_ecckd_sw_host_$p" "$sw" > sw-host.log 2>&1
      "$bindir/ecrad_acc_ecckd_sw_refresh_$p" "$sw" > refresh.log 2>&1
      "$bindir/ecrad_acc_ecckd_sw_units_$p" "$sw" > units.log 2>&1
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
      if "$bindir/ecrad_acc_ecckd_sw_refresh_$p" "$sw" missing-present > missing-cycle.log 2>&1; then exit 1; fi
      grep -q 'no information present on solar cycle' missing-cycle.log
      grep -q 'launch CUDA kernel.*calc_optical_depth_acc' missing-cycle.log
      grep -q 'launch CUDA kernel.*gas_optics_sw_acc' missing-cycle.log
      if grep -q 'launch CUDA kernel.*calc_incoming_sw_acc' missing-cycle.log; then exit 1; fi
      for scale in 1 2; do
        python3 "$src/test/ifs/private_ecckd_sw_snapshot.py" --precision "$p" \
          --reference "$gas_reference/$p/candidate/present/capture-$scale.bin" \
          --candidate "sw-host-scale$scale.bin" > "gas-snapshot-$scale.log"
      done
      ( cd lw-device && "$bindir/ecrad_acc_tripleclouds_lw_$p" > test.log 2>&1 )
      grep -q 'PASS private LW recurrence and stale controls' lw-device/test.log
      test "$(grep -c 'LW_METRIC pass=' lw-device/test.log)" -eq 6
      test "$(grep -c 'launch CUDA kernel.*tripleclouds_adding_up_lw_acc' lw-device/test.log)" -eq 10
      test "$(grep -c 'launch CUDA kernel.*tripleclouds_sweep_down_lw_acc' lw-device/test.log)" -eq 560
      python3 "$src/test/ifs/private_tripleclouds_lw_snapshot.py" --precision "$p" \
        --reference "$lw_reference/$p-donor/device-snapshot.bin" --candidate lw-device/device-snapshot.bin > lw-device/snapshot.log
    fi
  )
done
