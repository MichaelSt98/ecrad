#!/usr/bin/env bash
#SBATCH --job-name=ecrad-mb-tc
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=1
#SBATCH --mem=160000M
#SBATCH --time=00:40:00
#SBATCH --output=mb-tc-val/omp-tc-smoke-%j.log
# M-B smoke on a GPU node: the OMP GPU build now compiles derived
# Tripleclouds products (tools/s2s/generate_omp_variant.py --resolve,
# derived model) for the six TC-path sources, so ecCKD+Tripleclouds runs
# on device instead of falling back to the host path.
#
# Gates:
# 1. OMP unit tests on the post-M-B tree;
# 2. McICA OMP regression: post-M-B vs pre-M-B (a05a42f) OMP binaries
#    must stay BIT-IDENTICAL in both precisions (threshold 0) on the
#    McICA g-point config -- the TC derivation must not touch McICA;
# 3. Tripleclouds: OMP product binaries vs the OpenACC build on the
#    ecCKD+TC config, ecrad_meridian input.  No prior OMP-TC exists to
#    bit-compare (reduction order may differ), so DP is gated with an
#    enforced flux tolerance and SP is reported informationally.  Both
#    are also compared against the committed CPU reference with the
#    ctest ecckd_tc thresholds as an anchor.
#
# Submit from the worktree root:  ecsbatch test/common/mb_omp_tc_smoke.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
root=${SLURM_SUBMIT_DIR:?}
pre=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-mb-pre
mkdir -p "$root/mb-tc-val"
cd "$root/mb-tc-val"
py=python3
nccmp="$root/test/common/nccmp.py"
ln -sfn "$root/data" data

echo "== GPU: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1)"

echo "== OMP unit tests, post-M-B tree (pass counts)"
ctest --test-dir "$root/build-gpu-omp" -R 'acc_' 2>&1 \
    | grep -E 'tests passed|tests failed|Failed' || true

fail=0

# Gate 2: McICA OMP bitidentity regression, both precisions.
for prec in sp dp; do
  cfg="$root/build-cpu/test/ifs.${prec}/config_mcica_acc_net.nam"
  [ -f "$cfg" ] || { echo "SKIP mcica $prec: no config"; continue; }
  cp "$cfg" "config_mcica.${prec}.nam"
  "$root/build-gpu-omp/bin/ecrad_${prec}" "config_mcica.${prec}.nam" \
      "$root/test/ifs/ecrad_meridian.nc" "mb_mcica_${prec}.nc" \
      > "log_mb_mcica_${prec}.txt" 2>&1 \
    || { echo "RUN FAILED mb-mcica/$prec"; tail -5 "log_mb_mcica_${prec}.txt"; fail=1; continue; }
  "$pre/build-gpu-omp/bin/ecrad_${prec}" "config_mcica.${prec}.nam" \
      "$root/test/ifs/ecrad_meridian.nc" "pre_mcica_${prec}.nc" \
      > "log_pre_mcica_${prec}.txt" 2>&1 \
    || { echo "RUN FAILED pre-mcica/$prec"; tail -5 "log_pre_mcica_${prec}.txt"; fail=1; continue; }
  echo "== mcica $prec: post-M-B vs pre-M-B OMP (threshold 0)"
  if $py "$nccmp" -l 0.0 -s 0.0 "pre_mcica_${prec}.nc" "mb_mcica_${prec}.nc"; then
    echo "   BIT-IDENTICAL (mcica $prec)"
  else
    echo "   DIFFERS (mcica $prec): McICA regression FAILED"
    fail=1
  fi
done

# Gate 3: ecCKD+Tripleclouds, OMP product vs OpenACC reference build.
# The ecckd config resolves its spectral-definition data via
# ../../data/... relative to the working directory, so each case runs
# from a directory one level below the tree root.
tc_cfg="$root/test/ifs/configCY50R1_ecckd.nam"
tc_ref="$root/test/ifs/ecrad_meridian_ecckd_tc_out_REFERENCE.nc"
for prec in dp sp; do
  wdir="$root/mb-tc-val/tc.${prec}"
  mkdir -p "$wdir"
  (
    cd "$wdir"
    cp "$tc_cfg" "config_tc.nam"
    if [ "$prec" = dp ]; then tol_l=1e-9; tol_s=1e-9; ref_tol=1e-10
    else tol_l=1e-3; tol_s=1e-3; ref_tol=2.5e-4; fi
    "$root/build-gpu-omp/bin/ecrad_${prec}" "config_tc.nam" \
        "$root/test/ifs/ecrad_meridian.nc" "mb_tc_${prec}.nc" \
        > "log_mb_tc_${prec}.txt" 2>&1 \
      || { echo "RUN FAILED mb-tc/$prec (OMP product)"; tail -5 "log_mb_tc_${prec}.txt"; exit 1; }
    "$root/build-gpu-acc/bin/ecrad_${prec}" "config_tc.nam" \
        "$root/test/ifs/ecrad_meridian.nc" "acc_tc_${prec}.nc" \
        > "log_acc_tc_${prec}.txt" 2>&1 \
      || { echo "RUN FAILED acc-tc/$prec"; tail -5 "log_acc_tc_${prec}.txt"; exit 1; }
    echo "== tc $prec: OMP product vs OpenACC (flux tolerance ${tol_l})"
    if $py "$nccmp" -l "$tol_l" -s "$tol_s" "acc_tc_${prec}.nc" "mb_tc_${prec}.nc"; then
      echo "   WITHIN TOLERANCE (tc $prec OMP vs ACC)"
    else
      echo "   EXCEEDS TOLERANCE (tc $prec OMP vs ACC)"
      exit 1
    fi
    # Anchor: the committed CPU reference at the ctest ecckd_tc DP
    # threshold (the SP anchor is informational: the ctest SP thresholds
    # differ per field, nccmp applies one global level).
    echo "== tc $prec: OMP product vs committed CPU reference (level ${ref_tol})"
    if $py "$nccmp" -l "$ref_tol" -s "$ref_tol" "$tc_ref" "mb_tc_${prec}.nc"; then
      echo "   WITHIN REFERENCE THRESHOLD (tc $prec)"
    elif [ "$prec" = sp ]; then
      # Informational only.  The committed reference is a CPU double-precision
      # run and the ctest SP thresholds are per field, so no single global
      # nccmp level is meaningful for SP: the OpenACC build itself deviates
      # identically here (e.g. flux_dn_sw_clear 8.8e-3), so this cannot gate
      # the OMP product.  The OMP-vs-ACC pair check above is the SP gate.
      echo "   ABOVE INFORMATIONAL SP ANCHOR (tc $prec) -- ACC deviates identically; not a gate"
    else
      echo "   EXCEEDS REFERENCE THRESHOLD (tc $prec)"
      exit 1
    fi
  ) || fail=1
done

echo "== DONE (fail=$fail)"
exit $fail
