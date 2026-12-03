#!/usr/bin/env bash
#SBATCH --job-name=ecrad-m2-gpu-val
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=1
#SBATCH --mem=160000M
#SBATCH --time=00:40:00
#SBATCH --output=m2-gpu-val/job-%j.log
# M2 GPU validation: run the locally built (cc80) ACC and OMP GPU binaries
# from the nams-gpu-maintainable worktree on a GPU node and validate the
# unified McICA g-point solvers against the CPU-executed flat solver
# reference (matched per-g-point random streams by design; see the
# "mcica_acc" comment in test/ifs/CMakeLists.txt and ECRAD_GPU_PORTING.md
# section 5).  Also runs the backend unit-test ctest sets.
#
# Submit from the worktree root:  ecsbatch test/common/m2_gpu_validate.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
root=${SLURM_SUBMIT_DIR:?}
mkdir -p "$root/m2-gpu-val"
cd "$root/m2-gpu-val"
py=python3
nccmp="$root/test/common/nccmp.py"
ln -sfn "$root/data" data

echo "== GPU: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1)"

# ---------------------------------------------------------------------------
# 1. Backend unit-test ctest sets (compile products from the local builds)
# ---------------------------------------------------------------------------
echo "== ACC unit tests (build-gpu-acc)"
ctest --test-dir "$root/build-gpu-acc" -R '_acc_' --output-on-failure 2>&1 | tail -4 || true

echo "== OMP unit tests (build-gpu-omp)"
ctest --test-dir "$root/build-gpu-omp" -R 'flux_helper_ranges' --output-on-failure 2>&1 | tail -4 || true

# ---------------------------------------------------------------------------
# 2. McICA g-point solver driver runs, both backends and precisions, using
#    the exact CPU-build mcica_acc configs; reference outputs are the frozen
#    CPU-executed results from the 212-test ctest baseline.
# ---------------------------------------------------------------------------
fail=0
for prec in sp dp; do
  cfgsrc="$root/build-cpu/test/ifs.${prec}/config_mcica_acc_net.nam"
  ref="$root/build-cpu/test/ifs.${prec}/output_ecrad_${prec}_mcica_acc_net.nc"
  [ -f "$cfgsrc" ] || { echo "SKIP $prec: no $cfgsrc"; continue; }
  [ -f "$ref" ]    || { echo "SKIP $prec: no reference $ref"; continue; }
  cp "$cfgsrc" config_mcica_acc_net.${prec}.nam
  for backend in acc omp; do
    bin="$root/build-gpu-${backend}/bin/ecrad_${prec}"
    [ -x "$bin" ] || { echo "MISSING binary $bin"; fail=1; continue; }
    echo "== $backend/$prec driver run"
    if ! "$bin" "config_mcica_acc_net.${prec}.nam" "$root/test/ifs/ecrad_meridian.nc" \
         "out_${backend}_${prec}.nc" > "log_${backend}_${prec}.txt" 2>&1; then
      echo "   RUN FAILED $backend/$prec:"; tail -5 "log_${backend}_${prec}.txt"; fail=1; continue
    fi
    echo "-- $backend/$prec vs CPU-flat reference (threshold 1e-3):"
    if $py "$nccmp" -l 1e-3 -s 1e-3 "$ref" "out_${backend}_${prec}.nc"; then
      echo "   PASS"
    else
      echo "   DIFF: matched-stream agreement should be near-exact for DP; inspect"
      fail=1
    fi
  done
  # cross-backend consistency
  if [ -f "out_acc_${prec}.nc" ] && [ -f "out_omp_${prec}.nc" ]; then
    echo "-- ACC vs OMP ($prec):"
    $py "$nccmp" -l 1e-3 -s 1e-3 "out_acc_${prec}.nc" "out_omp_${prec}.nc" \
      && echo "   PASS" || { echo "   DIFF"; fail=1; }
  fi
done

echo "== DONE (fail=$fail); logs and outputs in $root/m2-gpu-val/"
exit $fail
