#!/usr/bin/env bash
#SBATCH --job-name=ecrad-m2-bitid
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=1
#SBATCH --mem=160000M
#SBATCH --time=00:40:00
#SBATCH --output=m2-gpu-val/bitid-job-%j.log
# M2 bit-identity check on a GPU node: the unified radiation_mcica_gpoint
# solvers (nams-gpu-maintainable) must produce output bit-identical to the
# base branch (ecckd-tripleclouds-gpu @ c669b7c) for the same backend,
# precision, compiler and flags.  Also records proper ctest pass counts for
# the backend unit-test sets.
#
# Submit from the worktree root:  ecsbatch test/common/m2_bitidentity.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
root=${SLURM_SUBMIT_DIR:?}
base=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint-base
mkdir -p "$root/m2-gpu-val"
cd "$root/m2-gpu-val"
py=python3
nccmp="$root/test/common/nccmp.py"
ln -sfn "$root/data" data

echo "== GPU: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1)"

echo "== ACC unit tests, M2 tree (pass counts)"
ctest --test-dir "$root/build-gpu-acc" -R '_acc_' 2>&1 | grep -E 'tests passed|tests failed' || true
echo "== OMP unit tests, M2 tree (pass counts)"
ctest --test-dir "$root/build-gpu-omp" -R 'flux_helper_ranges' 2>&1 | grep -E 'tests passed|tests failed' || true
echo "== ACC unit tests, base tree (pass counts)"
ctest --test-dir "$base/build-gpu-acc" -R '_acc_' 2>&1 | grep -E 'tests passed|tests failed' || true

fail=0
for prec in sp dp; do
  cfg="$root/build-cpu/test/ifs.${prec}/config_mcica_acc_net.nam"
  [ -f "$cfg" ] || { echo "SKIP $prec: no config"; continue; }
  cp "$cfg" "config_mcica_acc_net.${prec}.nam"
  "$root/build-gpu-acc/bin/ecrad_${prec}" "config_mcica_acc_net.${prec}.nam" \
      "$root/test/ifs/ecrad_meridian.nc" "m2_${prec}.nc" > "log_m2_${prec}.txt" 2>&1 \
    || { echo "RUN FAILED m2/$prec"; tail -5 "log_m2_${prec}.txt"; fail=1; continue; }
  "$base/build-gpu-acc/bin/ecrad_${prec}" "config_mcica_acc_net.${prec}.nam" \
      "$root/test/ifs/ecrad_meridian.nc" "base_${prec}.nc" > "log_base_${prec}.txt" 2>&1 \
    || { echo "RUN FAILED base/$prec"; tail -5 "log_base_${prec}.txt"; fail=1; continue; }
  echo "== $prec: M2 vs base (threshold 0 = bit-identity expected)"
  if $py "$nccmp" -l 0.0 -s 0.0 "base_${prec}.nc" "m2_${prec}.nc"; then
    echo "   BIT-IDENTICAL ($prec)"
  else
    echo "   DIFFERS ($prec): see max errors above"
    fail=1
  fi
done

echo "== DONE (fail=$fail)"
exit $fail
