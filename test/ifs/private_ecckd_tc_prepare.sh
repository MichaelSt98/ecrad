#!/usr/bin/env bash
# Prepare manifests only; this script never submits or runs a GPU job.
set -euo pipefail
src=$(realpath "${1:?source worktree}")
build=$(realpath "${2:?finished clean combined build}")
out=$(realpath "${3:?existing empty provenance directory}")
baseline=${4:?baseline commit for source listing}
records=$(realpath "${5:?clean-build source snapshots and logs}")
case "$out/" in "$src/"*|"$build/"*) echo 'Provenance must be outside source/build' >&2; exit 1;; esac
test -z "$(find "$out" -mindepth 1 -maxdepth 1 -print -quit)"
revision=$(git -C "$src" rev-parse HEAD)
build_revision=$(cat "$records/revision.txt")
test "$build_revision" = "$revision"
cmp "$records/source-before.json" "$records/source-after.json"
test -s "$records/configure.log"
test -s "$records/build.log"
cp "$records/configure.log" "$out/configure.log"
cp "$records/build.log" "$out/build.log"
printf '%s\n' "$build_revision" > "$out/build-source-revision.txt"
git -C "$src" diff --exit-code HEAD -- > "$out/tracked-diff.txt"
git -C "$src" status --porcelain --untracked-files=all > "$out/status.txt"
test ! -s "$out/status.txt"
PYTHONDONTWRITEBYTECODE=1 python3 - "$src" "$revision" "$records/source-before.json" <<'PY'
import importlib.util, json, sys
from pathlib import Path
sys.dont_write_bytecode = True
src = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location('audit', src / 'test/ifs/private_tc_lw_manifest.py')
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)
with open(sys.argv[3]) as f:
    recorded = json.load(f)
if audit.source_manifest(src, sys.argv[2]) != recorded:
    raise SystemExit('build-time source snapshot differs from committed source')
PY
mkdir "$out/build-records"
cp "$records/revision.txt" "$records/source-before.json" "$records/source-after.json" \
  "$records/source-hashes.txt" "$out/build-records/"
git -C "$src" ls-tree -r --full-tree "$baseline" > "$out/baseline-tree.txt"
git -C "$src" ls-tree -r --full-tree "$revision" > "$out/source-tree.txt"
git -C "$src" diff --name-status "$baseline" "$revision" > "$out/baseline-diff.txt"
git -C "$src" diff --name-status "$build_revision" "$revision" > "$out/build-source-diff.txt"
for option in ECRAD_ENABLE_PRIVATE_OPENACC ECRAD_PRIVATE_OPENACC_REGIONS_TEST \
  ECRAD_PRIVATE_OPENACC_TABLES_TEST ECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST \
  ECRAD_PRIVATE_OPENACC_TC_LW_TEST ENABLE_SINGLE_PRECISION; do
  grep -q "^${option}:BOOL=ON$" "$build/CMakeCache.txt"
done
grep -q '^ECRAD_PRIVATE_OPENACC_ARCH:STRING=cc80$' "$build/CMakeCache.txt"
test -s "$build/compile_commands.json"
ninja -C "$build" -t commands > "$out/commands.txt"
python3 "$src/test/ifs/private_ecckd_tc_build_check.py" "$src" "$build" "$out/commands.txt" > "$out/compile-check.txt"
grep -q COMBINED_COMPILE_COMMANDS_PASSED "$out/compile-check.txt"
nvfortran --version > "$out/compiler.txt"
cmake --version > "$out/cmake-version.txt"
ninja --version > "$out/ninja-version.txt"
nf-config --all > "$out/netcdf-config.txt"
mkdir "$out/ldd"
: > "$out/external-paths.txt"
for p in sp dp; do
  for kind in tripleclouds_regions tripleclouds_regions_aba ecckd_tables ecckd_optics ecckd_sw_host ecckd_sw_refresh ecckd_sw_units gas_assert_units tripleclouds_lw; do
    exe="$build/openacc.$p/ecrad_acc_${kind}_$p"
    test -x "$exe"
    ldd "$exe" > "$out/ldd/$kind-$p.txt"
    if grep -q 'not found' "$out/ldd/$kind-$p.txt"; then echo "Missing runtime library: $exe" >&2; exit 1; fi
    awk '$2=="=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' "$out/ldd/$kind-$p.txt" >> "$out/external-paths.txt"
  done
  image="$build/openacc.$p/libecrad_private_acc.$p.so"
  test -f "$image"
  ldd "$image" > "$out/ldd/private-image-$p.txt"
  if grep -q 'not found' "$out/ldd/private-image-$p.txt"; then echo "Missing runtime library: $image" >&2; exit 1; fi
  awk '$2=="=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' "$out/ldd/private-image-$p.txt" >> "$out/external-paths.txt"
done
for tool in nvfortran nvc cmake ninja ncdump nf-config python3 ecbuild; do
  readlink -f "$(command -v "$tool")" >> "$out/external-paths.txt"
done
ecbuild_root=$(dirname "$(dirname "$(readlink -f "$(command -v ecbuild)")")")
find "$ecbuild_root/lib/cmake/ecbuild" "$ecbuild_root/share/ecbuild" -type f -print >> "$out/external-paths.txt"
find "$(nf-config --includedir)" -maxdepth 1 -type f -print >> "$out/external-paths.txt"
for file in configure.log build.log build-source-revision.txt build-source-diff.txt \
  baseline-tree.txt source-tree.txt baseline-diff.txt commands.txt compile-check.txt \
  compiler.txt cmake-version.txt ninja-version.txt netcdf-config.txt; do
  printf '%s\n' "$out/$file" >> "$out/external-paths.txt"
done
find "$out/ldd" -type f -print >> "$out/external-paths.txt"
find "$out/build-records" -type f -print >> "$out/external-paths.txt"
sort -u "$out/external-paths.txt" -o "$out/external-paths.txt"
test -s "$out/external-paths.txt"
while IFS= read -r path; do test -f "$path"; sha256sum "$path"; done < "$out/external-paths.txt" > "$out/external.sha256"
sha256sum -c "$out/external.sha256" > "$out/external-check.txt"
helper="$src/test/ifs/private_tc_lw_manifest.py"
python3 "$helper" create --source "$src" --build "$build" --revision "$revision" --manifest "$out/manifest.json" > "$out/manifest-create.txt"
manifest_sha=$(sha256sum "$out/manifest.json" | cut -d' ' -f1)
helper_sha=$(sha256sum "$helper" | cut -d' ' -f1)
external_sha=$(sha256sum "$out/external.sha256" | cut -d' ' -f1)
python3 - "$out/manifest.json" "$helper_sha" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    actual = json.load(f)['source']['test/ifs/private_tc_lw_manifest.py']['sha256']
if actual != sys.argv[2]:
    raise SystemExit('helper hash does not match committed-source manifest')
PY
python3 "$helper" verify --source "$src" --build "$build" --revision "$revision" \
  --manifest "$out/manifest.json" --digest "$manifest_sha" > "$out/manifest-check.txt"
printf 'revision=%s\nbuild_revision=%s\nmanifest_sha256=%s\nhelper_sha256=%s\nexternal_sha256=%s\n' \
  "$revision" "$build_revision" "$manifest_sha" "$helper_sha" "$external_sha" > "$out/audit-inputs.txt"
echo 'Provenance prepared; no GPU job submitted.'
