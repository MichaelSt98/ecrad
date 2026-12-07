#!/usr/bin/env bash
# Taumol twin generation gate (M-G G1, roadmap C2): the GPU taumol
# twins are GENERATED from the directive-free CPU units.  For every
# band configured in tools/s2s/taumol_gpu_config.py:
#  1. two independent regenerations are byte-identical (determinism),
#  2. the product is byte-identical with the pinned reference in
#     tools/s2s/reference/ (generated-vs-reference agreement),
#  3. while a committed hand twin still exists, the statement gate
#     (--check) against it passes, and
#  4. the signature drift check (--inventory) passes.
#
# Since the M-G close-out the hand twins are retired: the GPU builds
# compile the generated products (generated at build time by CMake from
# the CPU sources), and the pinned references are the compile-time
# contract -- CPU edits without a config/reference update fail (2).
# Pure-stdlib python, Loki-free.
#
# Usage: run_s2s_taumol_check.sh <python> <ecrad-source-dir>
set -uo pipefail
python_exe=$1
source_dir=$2
s2s=$source_dir/tools/s2s
gen=$s2s/generate_taumol_gpu.py
for f in "$gen" "$s2s/taumol_gpu_config.py"; do
    if [ ! -r "$f" ]; then
        echo "taumol generation check: missing $f"
        exit 2
    fi
done
bands=$("$python_exe" -c "import sys; sys.path.insert(0, '$s2s'); from taumol_gpu_config import BAND_CONFIGS; print(' '.join(sorted(BAND_CONFIGS)))") || exit 2
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
rc=0
for band in $bands; do
    cpu="$source_dir/ifsrrtm/$band.F90"
    twin="$source_dir/ifsrrtm/${band}_gpu.F90"
    reference="$s2s/reference/${band}_gpu.F90.gen"
    if [ ! -r "$cpu" ]; then
        echo "taumol generation check: missing $cpu"
        rc=1
        continue
    fi
    if ! "$python_exe" "$gen" --inventory "$cpu" > "$out/$band.inv" 2>&1; then
        cat "$out/$band.inv"
        echo "taumol generation check: inventory/drift FAILED for $band"
        rc=1
        continue
    fi
    if ! "$python_exe" "$gen" --emit "$cpu" "$out/$band.a.F90" > "$out/$band.emit1" 2>&1; then
        cat "$out/$band.emit1"
        echo "taumol generation check: emit FAILED for $band"
        rc=1
        continue
    fi
    if ! "$python_exe" "$gen" --emit "$cpu" "$out/$band.b.F90" > "$out/$band.emit2" 2>&1; then
        cat "$out/$band.emit2"
        echo "taumol generation check: second emit FAILED for $band"
        rc=1
        continue
    fi
    if ! cmp -s "$out/$band.a.F90" "$out/$band.b.F90"; then
        echo "taumol generation check: independent regenerations differ" \
             "(determinism) for $band"
        rc=1
    fi
    if [ -r "$reference" ]; then
        if ! cmp -s "$reference" "$out/$band.a.F90"; then
            echo "taumol generation check: product differs from pinned" \
                 "reference $reference for $band (agreement)"
            rc=1
        fi
    else
        echo "taumol generation check: no pinned reference for $band" \
             "(expected $reference)"
        rc=1
    fi
    if [ -r "$twin" ]; then
        if ! "$python_exe" "$gen" --check "$cpu" > "$out/$band.chk" 2>&1; then
            cat "$out/$band.chk"
            echo "taumol generation check: statement gate FAILED for $band"
            rc=1
        fi
    fi
done
if [ "$rc" -eq 0 ]; then
    echo "taumol generation check: PASSED (determinism + reference" \
         "agreement)"
fi
exit "$rc"
