#!/usr/bin/env bash
# Prepare a new isolated audit and submit exactly one job. All hashes are
# computed here, not copied from terminal output. The result directory must
# already exist and be empty, outside both source and build trees.
set -euo pipefail
src=$(realpath "${1:?source worktree}")
build=$(realpath "${2:?build directory}")
reference=$(realpath "${3:?frozen donor results}")
results=$(realpath "${4:?empty isolated results directory}")
baseline=${5:?baseline commit for source-tree audit}
case "$results/" in "$src/"*|"$build/"*) echo 'Results must be isolated' >&2; exit 1;; esac
if [[ -n $(find "$results" -mindepth 1 -maxdepth 1 -print -quit) ]]; then
  echo 'Results directory must be empty' >&2
  exit 1
fi
helper="$src/test/ifs/private_tc_lw_manifest.py"
runner="$src/test/ifs/private_tripleclouds_lw_gpu.sbatch"
revision=$(git -C "$src" rev-parse HEAD)
git -C "$src" diff --exit-code HEAD -- > "$results/tracked-diff.log"
git -C "$src" status --porcelain --untracked-files=all > "$results/status.log"
test ! -s "$results/status.log"
git -C "$src" ls-tree -r --full-tree "$baseline" > "$results/source-baseline-git-tree.txt"
git -C "$src" ls-tree -r --full-tree "$revision" > "$results/source-head-git-tree.txt"
git -C "$src" diff --name-status "$baseline" "$revision" > "$results/baseline-diff.txt"
manifest="$results/manifest.json"
python3 "$helper" create --source "$src" --build "$build" --revision "$revision" --manifest "$manifest" \
  > "$results/manifest-create.log"
manifest_sha=$(sha256sum "$manifest" | cut -d' ' -f1)
helper_sha=$(sha256sum "$helper" | cut -d' ' -f1)
python3 - "$manifest" "$helper_sha" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    actual = json.load(f)['source']['test/ifs/private_tc_lw_manifest.py']['sha256']
if actual != sys.argv[2]:
    raise SystemExit('helper hash does not match the committed-source manifest')
PY
python3 "$helper" verify --source "$src" --build "$build" --revision "$revision" \
  --manifest "$manifest" --digest "$manifest_sha" > "$results/manifest-verify.log"
printf 'revision=%s\nmanifest_sha256=%s\nhelper_sha256=%s\n' \
  "$revision" "$manifest_sha" "$helper_sha" > "$results/submission-inputs.txt"
# ECMWF's wrapper can create logs in its working directory on rejection.
# Submit from the isolated directory, never from the source or build tree.
cd "$results"
sbatch -p gpu_debug --output="$results/slurm-%j.log" "$runner" \
  "$src" "$build" "$reference" "$results" "$manifest" "$manifest_sha" "$helper_sha" "$revision"
