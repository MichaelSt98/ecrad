#!/usr/bin/env bash
# Run inside an exclusive MI350P allocation with AFAR and NetCDF loaded.
# Arguments: release build, benchmark input, SP and DP CPU binaries,
# new output directory. Use ECRAD_MI350_PRECISIONS=sp for tuning passes
# (pass "-" for CPU_DP). Set ECRAD_MI350_TILES to override the tile sweep or
# ECRAD_MI350_RESIDENT_REFERENCE to check against a previous resident matrix.
set -euo pipefail

if [[ $# != 5 ]]; then
    echo "Usage: $0 BUILD INPUT CPU_SP CPU_DP OUTPUT" >&2
    exit 2
fi

build=$(realpath "$1")
input=$(realpath "$2")
cpu_sp=$3
cpu_dp=$4
output=$(realpath -m "$5")
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
python="$build/test/common/nccmp_venv/bin/python"
fixture="$repo/test/reproduction/tripleclouds-node"
case ${ECRAD_MI350_PRECISIONS:-both} in
    sp) precisions=(sp); test_precision=sp ;;
    dp) precisions=(dp); test_precision=dp ;;
    both) precisions=(sp dp); test_precision='(sp|dp)' ;;
    *) echo 'ECRAD_MI350_PRECISIONS must be sp, dp, or both' >&2; exit 2 ;;
esac
read -r -a tiles <<< "${ECRAD_MI350_TILES:-8192 8480}"
export OMP_TARGET_OFFLOAD=MANDATORY OMP_NUM_THREADS=1
ulimit -c 0
mkdir "$output"

# Building the driver targets directly does not build the CTest namelists.
configs=()
for precision in "${precisions[@]}"; do
    for mode in tc tc_no_lw_scattering tc_bands noaer tc_minimal tc_mixed_sw tc_mixed_lw tc_lw_fallback; do
        configs+=("config_ecckd_${mode}_${precision}_net")
    done
done
cmake --build "$build" --target "${configs[@]}" > "$output/ctest-configs.log" 2>&1

# Keep CTest thresholds intact; save failures separately from benchmark
# correctness. The node matrix also checks finite results and masks,
# unchanged pressure, device execution and the original DP flux gates.
ctest --test-dir "$build" --output-on-failure \
    -R "_${test_precision}_(omp_tripleclouds_(lw|sw)_block|ecckd_(tc|noaer))" \
    > "$output/ctest.log" 2>&1 || ctest_failed=$?

# First exercise the real-data path on a 64-column tile and one-column tail.
# Keep incomplete runs out of the performance matrix.
PYTHONPATH="$repo/test${PYTHONPATH:+:$PYTHONPATH}" "$python" -B - "$input" "$output" <<'PY'
from pathlib import Path
import sys
from benchmark_tripleclouds_node import shard_input
_, columns = shard_input(Path(sys.argv[1]), Path(sys.argv[2]), 1, column_limit=65)
assert columns == 65
PY
for precision in "${precisions[@]}"; do
    template="$fixture/milestone-34350429-$precision/gpu-nproma-32-tile-8192-resident.nam"
    sed -E -e "s|^([[:space:]]*directory_name[[:space:]]*=).*|\1 \"$repo/data\",|" \
        -e 's/^([[:space:]]*iendcol[[:space:]]*=).*/\1 65,/' \
        -e 's/^([[:space:]]*nrepeat[[:space:]]*=).*/\1 2,/' \
        "$template" > "$output/smoke-$precision.nam"
    ROCR_VISIBLE_DEVICES=0 ECRAD_FULL_BATCH_SIZE=2 ECRAD_ACC_RESIDENT_FIELDS=1 \
        "$build/bin/ecrad_ifs_blocked_$precision" \
        "$output/smoke-$precision.nam" "$output/input-gpu-0.nc" "$output/smoke-$precision.nc" \
        > "$output/smoke-$precision.log" 2>&1
done

for precision in "${precisions[@]}"; do
    if [[ $precision == sp ]]; then
        cpu=$cpu_sp
        validation=(--record-sp-baseline)
    else
        cpu=$cpu_dp
        validation=()
    fi
    if [[ -n ${ECRAD_MI350_RESIDENT_REFERENCE:-} ]]; then
        validation+=(--resident-reference "$ECRAD_MI350_RESIDENT_REFERENCE/$precision")
    fi
    "$python" "$repo/test/benchmark_tripleclouds_node.py" \
        --backend rocm --gpus 2 --cores 128 --tiles "${tiles[@]}" \
        --data-dir "$repo/data" --input "$input" \
        --config "$fixture/milestone-34350429-$precision/gpu-nproma-32-tile-8192-resident.nam" \
        --cpu "$(realpath "$cpu")" --gpu "$build/bin/ecrad_ifs_blocked_$precision" \
        --precision "$precision" --output "$output/$precision" "${validation[@]}"
done

exit "${ctest_failed:-0}"
