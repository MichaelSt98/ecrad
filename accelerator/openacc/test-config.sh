#!/usr/bin/env bash
# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
set -euo pipefail

if [[ $# < 2 || $# > 3 ]]; then
    echo "Usage: $0 BIN_DIR NEW_OUTPUT_DIRECTORY [acc-host|device]" >&2
    exit 2
fi

src=$(cd "$(dirname "$0")/../.." && pwd)
bin=$(cd "$1" && pwd)
mode=${3:-acc-host}
case $mode in
    acc-host) export CUDA_VISIBLE_DEVICES=-1 ;;
    device) ;;
    *) echo "Unsupported test mode: $mode" >&2; exit 2 ;;
esac
export ECRAD_IFS_EXECUTION=$mode ECRAD_FULL_BATCH_SIZE=0 OMP_NUM_THREADS=1 ACC_DEVICE_TYPE=nvidia

mkdir "$2"
cd "$2"
ln -s "$src/data" data
template="$src/test/ifs/configCY50R1.nam"
input="$src/test/ifs/ecrad_meridian.nc"
sed -E 's|^([[:space:]]*directory_name[[:space:]]*=).*|\1 "data",|;
        s/^([sl]w_solver_name[[:space:]]*=).*/\1 "McICA ACC",/;
        s/^(istartcol[[:space:]]*=).*/\1 5,/;
        s/^(iendcol[[:space:]]*=).*/\1 29,/;
        s/^(nblocksize[[:space:]]*=).*/\1 7,/' "$template" > valid.nam
sed -E 's/^(gas_model_name[[:space:]]*=).*/\1 "ECCKD",/' valid.nam > wrong-gas.nam
sed -E 's/^(lw_solver_name[[:space:]]*=).*/\1 "McICA",/' valid.nam > wrong-solver.nam
sed -E 's/^(do_clear[[:space:]]*=).*/\1 false,/' valid.nam > no-clear.nam

for precision in sp dp; do
    driver="$bin/ecrad_ifs_select_$precision"
    "$driver" valid.nam "$input" "valid-$precision.nc" > "valid-$precision.log" 2>&1
    [[ -s valid-$precision.nc ]]
    for case_name in wrong-gas wrong-solver no-clear; do
        prefix="$case_name-$precision"
        if "$driver" "$case_name.nam" "$input" "$prefix.nc" > "$prefix.log" 2>&1; then
            echo "Unexpected acceptance of $case_name in $mode ($precision)" >&2
            exit 1
        fi
        [[ ! -e $prefix.nc ]]
        if [[ $case_name == no-clear ]]; then
            grep -F 'Private OpenACC requires LW, SW, clear-sky and direct-SW fluxes' "$prefix.log"
        else
            grep -F 'Private OpenACC requires RRTMG-IFS and McICA ACC in both wavebands' "$prefix.log"
        fi
    done
done
