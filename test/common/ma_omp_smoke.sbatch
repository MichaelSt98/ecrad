#!/usr/bin/env bash
#SBATCH --job-name=ecrad-ma-omp
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=1
#SBATCH --mem=160000M
#SBATCH --time=00:40:00
#SBATCH --output=ma-omp-val/omp-smoke-%j.log
# M-A smoke on a GPU node: after retiring the hand OpenMP text of the
# McICA g-point solvers, the OMP GPU build compiles the --resolve
# products instead of the (formerly dual-backend) committed sources.
# The compiled text is proven preprocess-identical (tools/s2s/
# preprocess_diff.py, committed references); this run validates the
# runtime path end to end: the post-M-A OMP binaries must produce
# output bit-identical to the pre-M-A (cf9a71b) OMP binaries, and the
# OMP unit-test set must pass on both trees.
#
# Submit from the worktree root:  ecsbatch test/common/ma_omp_smoke.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
root=${SLURM_SUBMIT_DIR:?}
pre=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-ma-pre
mkdir -p "$root/ma-omp-val"
cd "$root/ma-omp-val"
py=python3
nccmp="$root/test/common/nccmp.py"
ln -sfn "$root/data" data

echo "== GPU: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1)"

echo "== OMP unit tests, post-M-A tree (pass counts)"
ctest --test-dir "$root/build-gpu-omp" -R 'flux_helper_ranges' 2>&1 \
    | grep -E 'tests passed|tests failed' || true
echo "== OMP unit tests, pre-M-A tree (pass counts)"
ctest --test-dir "$pre/build-gpu-omp" -R 'flux_helper_ranges' 2>&1 \
    | grep -E 'tests passed|tests failed' || true

fail=0
for prec in sp dp; do
  cfg="$root/build-cpu/test/ifs.${prec}/config_mcica_acc_net.nam"
  [ -f "$cfg" ] || { echo "SKIP $prec: no config"; continue; }
  cp "$cfg" "config_mcica.${prec}.nam"
  "$root/build-gpu-omp/bin/ecrad_${prec}" "config_mcica.${prec}.nam" \
      "$root/test/ifs/ecrad_meridian.nc" "ma_${prec}.nc" > "log_ma_${prec}.txt" 2>&1 \
    || { echo "RUN FAILED ma/$prec"; tail -5 "log_ma_${prec}.txt"; fail=1; continue; }
  "$pre/build-gpu-omp/bin/ecrad_${prec}" "config_mcica.${prec}.nam" \
      "$root/test/ifs/ecrad_meridian.nc" "pre_${prec}.nc" > "log_pre_${prec}.txt" 2>&1 \
    || { echo "RUN FAILED pre/$prec"; tail -5 "log_pre_${prec}.txt"; fail=1; continue; }
  echo "== $prec: post-M-A vs pre-M-A OMP (threshold 0 = bit-identity expected)"
  if $py "$nccmp" -l 0.0 -s 0.0 "pre_${prec}.nc" "ma_${prec}.nc"; then
    echo "   BIT-IDENTICAL ($prec)"
  else
    echo "   DIFFERS ($prec): see max errors above"
    fail=1
  fi
done

echo "== DONE (fail=$fail)"
exit $fail
