#!/usr/bin/env bash
# S2S generation determinism + agreement gate (M5 reproducibility gate,
# ECRAD_GPU_PORTING.md section 3): regenerates the S2S products
# independently of the build and verifies
#  1. byte agreement of every product with the committed source, and
#  2. byte identity of the fresh regeneration with the build's products.
#
# Usage: run_s2s_generation_check.sh <python> <ecrad-source-dir> <build-s2s-dir>
set -uo pipefail
python_exe=$1
source_dir=$2
gen_dir=$3
s2s=$source_dir/tools/s2s
lw=$source_dir/radiation/radiation_mcica_gpoint_lw.F90
sw=$source_dir/radiation/radiation_mcica_gpoint_sw.F90
for f in "$lw" "$sw" "$s2s/flatten_wrapper.py" "$s2s/generate_omp_variant.py"; do
    if [ ! -r "$f" ]; then
        echo "S2S generation check: missing $f"
        exit 2
    fi
done
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
if ! "$python_exe" "$s2s/flatten_wrapper.py" generate "$lw" "$sw" \
        --outdir "$out" > "$out/flatten.log" 2>&1; then
    cat "$out/flatten.log"
    echo "S2S generation check: flattener generation FAILED"
    exit 1
fi
for unit in radiation_mcica_gpoint_lw radiation_mcica_gpoint_sw; do
    if ! "$python_exe" "$s2s/generate_omp_variant.py" \
            --resolve "$source_dir/radiation/$unit.F90" \
            "$out/$unit.F90.omp" \
            > "$out/$unit.omp.log" 2>&1; then
        cat "$out/$unit.omp.log"
        echo "S2S generation check: OpenMP variant FAILED for $unit"
        exit 1
    fi
done
rc=0
for unit in radiation_mcica_gpoint_lw radiation_mcica_gpoint_sw; do
    for suffix in .F90 .F90.omp; do
        product="$gen_dir/$unit$suffix"
        fresh="$out/$unit$suffix"
        if [ ! -r "$product" ]; then
            echo "S2S generation check: missing build product $product" \
                 "(run the ecrad_s2s_generate target first)"
            rc=1
            continue
        fi
        # The flattened wrapper (.F90) must equal the committed source; the
        # resolved OpenMP variant (.F90.omp) must equal the committed
        # reference product (M-A retirement: the OMP GPU build compiles
        # this text, so every regeneration is pinned to the reference).
        case "$suffix" in
            .F90) reference="$source_dir/radiation/$unit.F90" ;;
            .F90.omp) reference="$source_dir/tools/s2s/reference/$unit$suffix" ;;
        esac
        if ! cmp -s "$reference" "$product"; then
            echo "S2S generation check: build product $product differs" \
                 "from $reference (agreement)"
            rc=1
        fi
        if ! cmp -s "$fresh" "$product"; then
            echo "S2S generation check: independent regeneration of" \
                 "$product is not byte-identical (determinism)"
            rc=1
        fi
    done
done
if [ "$rc" -eq 0 ]; then
    echo "S2S generation check: PASSED (agreement + determinism)"
fi
exit "$rc"
