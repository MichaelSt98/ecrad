#!/usr/bin/env bash
# S2S directive-translation gate (M4, ECRAD_GPU_PORTING.md section 3):
# the table-driven ACC->OMP translation must equal the hand-written OpenMP
# blocks of the unified dual-backend sources (zero MISMATCH verdicts) and
# the tool must be deterministic (two runs produce an identical report).
#
# Usage: run_s2s_validation.sh <python-executable> <ecrad-source-dir>
set -uo pipefail
python_exe=$1
source_dir=$2
tool=$source_dir/tools/s2s/translate_directives.py
sources=("$source_dir/radiation/radiation_mcica_gpoint_lw.F90"
         "$source_dir/radiation/radiation_mcica_gpoint_sw.F90")
for f in "${sources[@]}"; do
    if [ ! -r "$f" ]; then
        echo "S2S gate: missing source $f"
        exit 2
    fi
done
out1=$(mktemp)
out2=$(mktemp)
trap 'rm -f "$out1" "$out2"' EXIT
"$python_exe" "$tool" validate "${sources[@]}" > "$out1" 2>&1
rc=$?
"$python_exe" "$tool" validate "${sources[@]}" > "$out2" 2>&1
if ! diff "$out1" "$out2" > /dev/null; then
    echo "S2S gate: validator is not deterministic (diff above):"
    diff "$out1" "$out2" | head -10
    exit 1
fi
cat "$out1"
if [ "$rc" -ne 0 ]; then
    echo "S2S gate: FAILED"
else
    echo "S2S gate: PASSED (deterministic, zero mismatches)"
fi
exit "$rc"
