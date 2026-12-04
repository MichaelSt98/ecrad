#!/bin/bash
# Nsight Systems profiling launcher for McICA GPU attribution; see
# RRTMG_MCICA_GPU_OPT_1.md. Requires an NVTX-enabled GPU build
# (-DENABLE_NVTX=ON) and nsys on PATH. Results are attribution only.
#
# Configuration is by environment variables:
#   ECRAD_BENCH_REFERENCE   Frozen reference directory (required)
#   ECRAD_GPU_PROFILE_BUILD NVTX-enabled GPU build directory (required)
#   ECRAD_PROFILE_PRECISION sp or dp (default sp)
#   ECRAD_PROFILE_OUT       Output directory (default: ./profile-<id>)
#SBATCH --job-name=rrtmg-mcica-profile
#SBATCH --partition=gpu_debug
#SBATCH --qos=dg
#SBATCH --time=00:20:00
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=4
#SBATCH --mem=0
set -e
module load prgenv/nvidia nvidia/24.5 netcdf4 python3 2>/dev/null || true
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M PYTHONDONTWRITEBYTECODE=1

: "${ECRAD_REPO:=$(cd "$(dirname "$0")/../.." && pwd)}"
: "${ECRAD_BENCH_PYTHON:=python3}"
: "${ECRAD_BENCH_REFERENCE:?Set ECRAD_BENCH_REFERENCE to the frozen baseline directory}"
: "${ECRAD_GPU_PROFILE_BUILD:?Set ECRAD_GPU_PROFILE_BUILD to the NVTX-enabled GPU build}"

cd "$ECRAD_REPO"
hostname
nvidia-smi topo -m
command -v nsys >/dev/null || { echo "nsys not on PATH" >&2; exit 2; }
"$ECRAD_BENCH_PYTHON" test/ifs/benchmark_rrtmg_mcica_profile.py
