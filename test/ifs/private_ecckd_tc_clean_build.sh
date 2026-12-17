#!/usr/bin/env bash
# New out-of-tree component build with committed-source checks before/after.
# No GPU execution and no coupled-driver target are included.
set -euo pipefail
src=$(realpath "${1:?clean source worktree}")
build=${2:?new build directory, which must not exist}
records=$(realpath "${3:?existing empty external build-record directory}")
build=$(realpath -m "$build")
case "$build/" in "$src/"*|"$records/"*) echo 'Build must be separate' >&2; exit 1;; esac
case "$records/" in "$src/"*|"$build/"*) echo 'Records must be separate' >&2; exit 1;; esac
test ! -e "$build"
test -z "$(find "$records" -mindepth 1 -maxdepth 1 -print -quit)"
revision=$(git -C "$src" rev-parse HEAD)
printf '%s\n' "$revision" > "$records/revision.txt"
capture_source() {
  PYTHONDONTWRITEBYTECODE=1 python3 - "$src" "$revision" "$1" <<'PY'
import importlib.util, json, sys
from pathlib import Path
sys.dont_write_bytecode = True
src = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location('audit', src / 'test/ifs/private_tc_lw_manifest.py')
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)
Path(sys.argv[3]).write_text(json.dumps(audit.source_manifest(src, sys.argv[2]), sort_keys=True, indent=2) + '\n')
PY
}
capture_source "$records/source-before.json"
cmake -S "$src" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DECRAD_ENABLE_PRIVATE_OPENACC=ON -DECRAD_PRIVATE_OPENACC_ARCH=cc80 \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_TESTS=ON -DENABLE_BITIDENTITY_TESTING=OFF -DENABLE_OMP=OFF \
  -DECRAD_PRIVATE_OPENACC_REGIONS_TEST=ON -DECRAD_PRIVATE_OPENACC_TABLES_TEST=ON \
  -DECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST=ON -DECRAD_PRIVATE_OPENACC_TC_LW_TEST=ON \
  '-DECRAD_Fortran_FLAGS=-O3 -Mrecursive' > "$records/configure.log" 2>&1
cmake --build "$build" --parallel "${ECRAD_BUILD_JOBS:-8}" --target \
  ecrad_acc_tripleclouds_regions_sp ecrad_acc_tripleclouds_regions_dp \
  ecrad_acc_tripleclouds_regions_aba_sp ecrad_acc_tripleclouds_regions_aba_dp \
  ecrad_acc_ecckd_tables_sp ecrad_acc_ecckd_tables_dp ecrad_acc_ecckd_optics_sp ecrad_acc_ecckd_optics_dp \
  ecrad_acc_ecckd_sw_host_sp ecrad_acc_ecckd_sw_host_dp ecrad_acc_ecckd_sw_refresh_sp ecrad_acc_ecckd_sw_refresh_dp \
  ecrad_acc_ecckd_sw_units_sp ecrad_acc_ecckd_sw_units_dp ecrad_acc_gas_assert_units_sp ecrad_acc_gas_assert_units_dp \
  ecrad_acc_tripleclouds_lw_sp ecrad_acc_tripleclouds_lw_dp ecrad_private_acc.sp ecrad_private_acc.dp \
  > "$records/build.log" 2>&1
ninja -C "$build" -t compdb > "$build/compile_commands.json"
capture_source "$records/source-after.json"
cmp "$records/source-before.json" "$records/source-after.json"
sha256sum "$records/source-before.json" "$records/source-after.json" > "$records/source-hashes.txt"
echo 'PASS clean combined build and unchanged committed source'
