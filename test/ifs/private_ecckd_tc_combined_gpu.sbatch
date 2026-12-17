#!/usr/bin/env bash
#SBATCH --job-name=ecrad-ecckd-tc-components
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --gpus-per-task=1
#SBATCH --mem=16G
#SBATCH --time=00:20:00
#SBATCH --qos=dg
set -euo pipefail
# Submit from an isolated results directory only, with an explicit --output
# path outside source/build. The reviewed gas parent is checked by the runner.
src=${1:?source}
build=${2:?build}
results=${3:?results parent}
provenance=${4:?provenance directory}
revision=${5:?source commit}
manifest_sha=${6:?source/build manifest SHA256}
helper_sha=${7:?helper SHA256}
external_sha=${8:?external manifest SHA256}
final_gas=${9:?reviewed final gas parent}
gas_reference=${10:?frozen gas reference}
lw_reference=${11:?frozen LW reference}
build_revision=${12:?commit checked out during clean build}
src=$(realpath "$src")
build=$(realpath "$build")
results=$(realpath "$results")
case "$(realpath "$PWD")/" in "$src/"*|"$build/"*) echo 'Submit from isolated results' >&2; exit 1;; esac
module load prgenv/nvidia nvidia/24.5 netcdf4 ecbuild/3.14.2 cmake/3.28.3 ninja/1.11.1 python3
out="$results/combined-$SLURM_JOB_ID"
mkdir "$out"
exec bash "$src/test/ifs/private_ecckd_tc_combined_run.sh" device "$src" "$build" "$out" "$provenance" \
  "$revision" "$manifest_sha" "$helper_sha" "$external_sha" "$final_gas" "$gas_reference" "$lw_reference" "$build_revision"
