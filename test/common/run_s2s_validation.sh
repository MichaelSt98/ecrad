#!/usr/bin/env bash
# S2S gates after the M-A retirement (ECRAD_GPU_PORTING.md section 3):
# the committed McICA g-point sources carry the OpenACC side only; the
# OpenMP side is reconstructed at build time (generate_omp_variant.py
# --resolve) from the table-driven translation plus the recorded config
# slices in tools/s2s/omp_variant_config.py.  Gates:
# 1. every ACC construct sits in exactly one site; every site is simple
#    (derivable) or config-mapped with a matching ACC signature; the
#    recorded OpenMP constructs pair with the ACC constructs with zero
#    MISMATCH verdicts (--check; also two-run deterministic);
# 2. the backend-resolved product equals the committed reference product
#    byte for byte -- the text the OMP GPU build compiles is pinned --
#    and regeneration is deterministic (two runs identical);
# 3. G0 taumol twin probe: per-element arithmetic of the CPU taumol
#    sources vs the hand `_gpu` family (band 7's specparm forms are the
#    recorded deviation; see tools/s2s/g0_taumol_compare.py).
#
# Usage: run_s2s_validation.sh <python-executable> <ecrad-source-dir>
set -uo pipefail
python_exe=$1
source_dir=$2
gen=$source_dir/tools/s2s/generate_omp_variant.py
reference=$source_dir/tools/s2s/reference
sources=("$source_dir/radiation/radiation_mcica_gpoint_lw.F90"
         "$source_dir/radiation/radiation_mcica_gpoint_sw.F90")
for f in "${sources[@]}"; do
    if [ ! -r "$f" ]; then
        echo "S2S gate: missing source $f"
        exit 2
    fi
done
for f in "$reference"/*.omp; do
    if [ ! -r "$f" ]; then
        echo "S2S gate: missing reference product $f"
        exit 2
    fi
done
if [ ! -r "$gen" ]; then
    echo "S2S gate: missing generator $gen"
    exit 2
fi
check_out=$(mktemp)
check_out2=$(mktemp)
gen_prod=$(mktemp)
gen_prod2=$(mktemp)
prod1=$(mktemp)
prod2=$(mktemp)
trap 'rm -f "$check_out" "$check_out2" "$gen_prod" "$gen_prod2" "$prod1" "$prod2"' EXIT
# Gate 1: site classification, config pairing and idempotence, twice
# (the report must be reproducible).
"$python_exe" "$gen" --check "${sources[0]}" "$gen_prod" > "$check_out" 2>&1
rc1=$?
"$python_exe" "$gen" --check "${sources[1]}" "$gen_prod" >> "$check_out" 2>&1
rc1=$((rc1 + $?))
"$python_exe" "$gen" --check "${sources[0]}" "$gen_prod" > "$check_out2" 2>&1
"$python_exe" "$gen" --check "${sources[1]}" "$gen_prod" >> "$check_out2" 2>&1
if ! diff "$check_out" "$check_out2" > /dev/null; then
    echo "S2S gate: generation check is not deterministic (diff above):"
    diff "$check_out" "$check_out2" | head -10
    exit 1
fi
cat "$check_out"
if [ "$rc1" -ne 0 ]; then
    echo "S2S gate: generation check FAILED"
    exit "$rc1"
fi
# Gate 2: the resolved product must equal the committed reference product
# byte for byte, and regenerate deterministically.
for unit in radiation_mcica_gpoint_lw radiation_mcica_gpoint_sw; do
    if ! "$python_exe" "$gen" --resolve "$source_dir/radiation/$unit.F90" \
            "$prod1" > /dev/null 2>&1; then
        echo "S2S gate: resolve FAILED for $unit"
        "$python_exe" "$gen" --resolve "$source_dir/radiation/$unit.F90" "$prod1"
        exit 1
    fi
    if ! cmp -s "$prod1" "$reference/$unit.F90.omp"; then
        echo "S2S gate: resolved product $unit differs from the committed" \
             "reference (the OMP build text must stay pinned)"
        diff "$reference/$unit.F90.omp" "$prod1" | head -10
        exit 1
    fi
    "$python_exe" "$gen" --resolve "$source_dir/radiation/$unit.F90" \
        "$prod2" > /dev/null 2>&1
    if ! cmp -s "$prod1" "$prod2"; then
        echo "S2S gate: resolve is not deterministic for $unit"
        exit 1
    fi
    echo "   resolved product of $unit equals the committed reference"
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
    trap 'rm -rf "$check_out" "$check_out2" "$gen_prod" "$gen_prod2" "$prod1" "$prod2" "$flat_out"' EXIT
    if ! "$python_exe" "$flat" validate "${sources[@]}" > "$check_out" 2>&1; then
        cat "$check_out"
        echo "S2S gate: flattener validation FAILED"
        exit 1
    fi
    tail -1 "$check_out"
    if ! "$python_exe" "$flat" generate "${sources[@]}" \
            --outdir "$flat_out" > "$check_out2" 2>&1; then
        cat "$check_out2"
        echo "S2S gate: flattener generation FAILED"
        exit 1
    fi
    grep -E 'agreement|determinism|round-trip' "$check_out2" | sed 's/^/   /'
else
    echo "S2S gate: flattener gate skipped (Loki not available in" \
         "$python_exe)"
fi
# Gate 3 (no Loki): G0 taumol twin probe.  Runs standalone (no Loki),
# so it is not skipped when Loki is unavailable.
g0=$source_dir/tools/s2s/g0_taumol_compare.py
if [ ! -r "$g0" ]; then
    echo "S2S gate: missing G0 probe $g0"
    exit 2
fi
if ! "$python_exe" "$g0" > "$check_out" 2>&1; then
    cat "$check_out"
    echo "S2S gate: G0 taumol probe FAILED"
    exit 1
fi
tail -1 "$check_out"
echo "S2S gate: PASSED (sites classified, config pairing clean, resolved" \
     "products pinned to the references, taumol twins clean)"
