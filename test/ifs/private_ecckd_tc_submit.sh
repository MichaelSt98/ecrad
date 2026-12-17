#!/usr/bin/env bash
# Submit once from an isolated results directory, deriving digests from the
# prepared provenance. Never copy a checksum manually into the job command.
set -euo pipefail
src=$(realpath "${1:?source worktree}")
build=$(realpath "${2:?clean combined build}")
provenance=$(realpath "${3:?prepared provenance}")
results=$(realpath "${4:?existing empty results directory}")
gas_reference=$(realpath "${5:?frozen gas reference}")
lw_reference=$(realpath "${6:?frozen LW reference}")
case "$results/" in "$src/"*|"$build/"*|"$provenance/"*) echo 'Results must be isolated' >&2; exit 1;; esac
test -z "$(find "$results" -mindepth 1 -maxdepth 1 -print -quit)"
value() {
  local key=$1
  test "$(grep -c "^${key}=" "$provenance/audit-inputs.txt")" -eq 1
  sed -n "s/^${key}=//p" "$provenance/audit-inputs.txt"
}
revision=$(value revision)
build_revision=$(value build_revision)
manifest_sha=$(value manifest_sha256)
helper_sha=$(value helper_sha256)
external_sha=$(value external_sha256)
for digest in "$manifest_sha" "$helper_sha" "$external_sha"; do [[ $digest =~ ^[0-9a-f]{64}$ ]]; done
test "$revision" = "$(git -C "$src" rev-parse HEAD)"
test "$build_revision" = "$revision"
test "$(cat "$provenance/build-source-revision.txt")" = "$revision"
parent=bccecc7e2a30509bebdc8fff87c4f36c7fcc3e70
git -C "$src" merge-base --is-ancestor "$parent" "$revision"
helper="$src/test/ifs/private_tc_lw_manifest.py"
printf '%s  %s\n' "$helper_sha" "$helper" | sha256sum -c - > "$results/helper-check.txt"
printf '%s  %s\n' "$external_sha" "$provenance/external.sha256" | sha256sum -c - > "$results/external-manifest-check.txt"
sha256sum -c "$provenance/external.sha256" > "$results/external-check.txt"
python3 "$helper" verify --source "$src" --build "$build" --revision "$revision" \
  --manifest "$provenance/manifest.json" --digest "$manifest_sha" > "$results/manifest-check.txt"
grep -q COMBINED_COMPILE_COMMANDS_PASSED "$provenance/compile-check.txt"
for p in sp dp; do
  ( cd "$gas_reference" && sha256sum -c "$p/candidate/present/capture-hashes.txt" ) > "$results/gas-$p-reference-check.txt"
  python3 "$src/test/ifs/private_tripleclouds_lw_snapshot.py" --precision "$p" \
    --reference "$lw_reference/$p-donor/device-snapshot.bin" --candidate "$lw_reference/$p-donor/device-snapshot.bin" \
    > "$results/lw-$p-reference-check.txt"
done
printf 'revision=%s\nparent=%s\nmanifest_sha256=%s\nhelper_sha256=%s\nexternal_sha256=%s\n' \
  "$revision" "$parent" "$manifest_sha" "$helper_sha" "$external_sha" > "$results/submission-inputs.txt"
cd "$results"
sbatch -p gpu_debug --output="$results/slurm-%j.log" "$src/test/ifs/private_ecckd_tc_combined_gpu.sbatch" \
  "$src" "$build" "$results" "$provenance" "$revision" "$manifest_sha" "$helper_sha" "$external_sha" \
  "$parent" "$gas_reference" "$lw_reference" "$build_revision"
