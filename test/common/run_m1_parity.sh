#!/bin/bash
# M1 parity check: CPU execution of ISolverMcICAACC (flat ACC bodies, no
# offload compiled) vs plain ISolverMcICA on identical inputs.
# Usage: run_m1_parity.sh <builddir> <workdir> [sp|dp] [extra change_namelist opts...]
set -e
BUILDDIR=$(cd "$1" && pwd); WORKDIR=$2; PREC=${3:-sp}; shift 3 || true
SRC=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$WORKDIR" && cd "$WORKDIR"
ln -sfn "$SRC/data" data

# Namelist A: default (ISolverMcICA)
"$SRC/test/common/change_namelist.sh" "$SRC/test/ifs/configCY50R1.nam" config_mcica.nam "directory_name='data'" "$@"
# Namelist B: ISolverMcICAACC selected for both directions
"$SRC/test/common/change_namelist.sh" "$SRC/test/ifs/configCY50R1.nam" config_mcicaacc.nam "directory_name='data'" \
  "lw_solver_name='McICA ACC '" "sw_solver_name='McICA ACC '" "$@"

INPUT=$SRC/test/ifs/ecrad_meridian.nc
BIN=$BUILDDIR/bin/ecrad_${PREC}
PY=${PY:-$BUILDDIR/test/common/nccmp_venv/bin/python3}

$BIN config_mcica.nam    "$INPUT" out_mcica_${PREC}.nc    > log_mcica_${PREC}.txt 2>&1
$BIN config_mcicaacc.nam "$INPUT" out_mcicaacc_${PREC}.nc > log_mcicaacc_${PREC}.txt 2>&1

"$PY" "$SRC/test/common/nccmp.py" -l 0.0 -s 0.0 out_mcica_${PREC}.nc out_mcicaacc_${PREC}.nc && \
  echo "PARITY OK (${PREC}): McICA == McICA ACC (CPU)" || \
  echo "PARITY FAIL (${PREC}): outputs differ"
