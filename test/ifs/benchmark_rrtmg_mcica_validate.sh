#!/bin/bash
# Controlled baseline/candidate GPU validation launcher; see
# RRTMG_MCICA_GPU_OPT_1.md. Single GPU, small column counts. Every case must
# produce finite and exactly equal saved outputs from both builds; cases that
# cannot run are reported as errors in results.json.
#
# Configuration is by environment variables:
#   ECRAD_BENCH_PYTHON          Python with netCDF4 and numpy (default python3)
#   ECRAD_REPO                  ecRad checkout (default: inferred)
#   ECRAD_INPUT                 Benchmark input NetCDF file (required)
#   ECRAD_GPU_BASELINE_BUILD    GPU build without the register cap (required)
#   ECRAD_GPU_CANDIDATE_BUILD   GPU build with the opt-in register cap
#   ECRAD_VALIDATION_COLUMNS    Columns per case (default 97)
#   ECRAD_VALIDATION_OFFSET     Changed-input slice start (default 137)
#   ECRAD_VALIDATION_OUT        Output directory (default: ./controlled-<id>)
#SBATCH --job-name=rrtmg-mcica-validate
#SBATCH --partition=gpu_debug
#SBATCH --qos=dg
#SBATCH --time=00:25:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --gpus-per-task=1
#SBATCH --mem=64G
set -e
module load prgenv/nvidia nvidia/24.5 netcdf4 python3 2>/dev/null || true
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M PYTHONDONTWRITEBYTECODE=1
export OMP_NUM_THREADS=1 ACC_DEVICE_TYPE=nvidia ACC_DEVICE_NUM=0

: "${ECRAD_REPO:=$(cd "$(dirname "$0")/../.." && pwd)}"
: "${ECRAD_BENCH_PYTHON:=python3}"
: "${ECRAD_INPUT:?Set ECRAD_INPUT to the benchmark input NetCDF file}"
: "${ECRAD_GPU_BASELINE_BUILD:?Set ECRAD_GPU_BASELINE_BUILD to the baseline GPU build}"
: "${ECRAD_GPU_CANDIDATE_BUILD:?Set ECRAD_GPU_CANDIDATE_BUILD to the candidate GPU build}"

cd "$ECRAD_REPO"
hostname
"$ECRAD_BENCH_PYTHON" test/ifs/benchmark_rrtmg_mcica_validate.py
