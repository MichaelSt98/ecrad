#!/usr/bin/env bash
# S2S gates (M4, ECRAD_GPU_PORTING.md section 3):
# 1. the table-driven ACC->OMP translation must equal the hand-written
#    OpenMP blocks of the unified dual-backend sources (zero MISMATCH
#    verdicts) and the validator must be deterministic (two runs produce
#    an identical report);
# 2. the OpenMP-variant generator must regenerate the mechanical subset of
#    the guard regions exactly (diff confined to simple regions, pairing
#    intact, regeneration a fixed point).
#
# Usage: run_s2s_validation.sh <python-executable> <ecrad-source-dir>
set -uo pipefail
python_exe=$1
source_dir=$2
tool=$source_dir/tools/s2s/translate_directives.py
gen=$source_dir/tools/s2s/generate_omp_variant.py
sources=("$source_dir/radiation/radiation_mcica_gpoint_lw.F90"
         "$source_dir/radiation/radiation_mcica_gpoint_sw.F90")
for f in "${sources[@]}"; do
    if [ ! -r "$f" ]; then
        echo "S2S gate: missing source $f"
        exit 2
    fi
done
if [ ! -r "$gen" ]; then
    echo "S2S gate: missing generator $gen"
    exit 2
fi
out1=$(mktemp)
out2=$(mktemp)
gen_out=$(mktemp)
gen_out2=$(mktemp)
trap 'rm -f "$out1" "$out2" "$gen_out" "$gen_out2"' EXIT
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
    echo "S2S gate: translation FAILED"
    exit "$rc"
fi
# Gate 2: generated OMP variant of each source, checked for confinement,
# pairing and idempotence.  The variant of a committed source must equal
# the source itself (mechanical subset closed exactly).
for f in "${sources[@]}"; do
    echo "== generate_omp_variant $(basename "$f")"
    if ! "$python_exe" "$gen" --check "$f" "$gen_out" > "$gen_out2" 2>&1; then
        cat "$gen_out2"
        echo "S2S gate: generation FAILED for $f"
        exit 1
    fi
    tail -1 "$gen_out2"
    if ! cmp -s "$f" "$gen_out"; then
        echo "S2S gate: generated variant differs from committed source $f"
        head -20 "$gen_out2"
        exit 1
    fi
done
# Gate 3 (requires Loki in $python_exe): wrapper flattener -- structural
# validation and byte-exact generation of the flattened variants.
flat=$source_dir/tools/s2s/flatten_wrapper.py
if [ ! -r "$flat" ]; then
    echo "S2S gate: missing flattener $flat"
    exit 2
fi
if "$python_exe" -c "import loki" 2>/dev/null; then
    flat_out=$(mktemp -d)
    trap 'rm -rf "$out1" "$out2" "$gen_out" "$gen_out2" "$flat_out"' EXIT
    if ! "$python_exe" "$flat" validate "${sources[@]}" > "$out1" 2>&1; then
        cat "$out1"
        echo "S2S gate: flattener validation FAILED"
        exit 1
    fi
    tail -1 "$out1"
    if ! "$python_exe" "$flat" generate "${sources[@]}" \
            --outdir "$flat_out" > "$out2" 2>&1; then
        cat "$out2"
        echo "S2S gate: flattener generation FAILED"
        exit 1
    fi
    grep -E 'agreement|determinism|round-trip' "$out2" | sed 's/^/   /'
else
    echo "S2S gate: flattener gate skipped (Loki not available in" \
         "$python_exe)"
fi
echo "S2S gate: PASSED (deterministic, zero mismatches, variants exact)"

