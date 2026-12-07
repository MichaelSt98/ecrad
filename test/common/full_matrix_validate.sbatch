#!/usr/bin/env bash
#SBATCH --job-name=ecrad-fmx-node
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=128
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=4
#SBATCH --mem=0
#SBATCH --time=01:00:00
#SBATCH --output=matrix-campaign/job-%j.log
# Full-matrix campaign (SP, 16960 columns, 4x A100 + 128 physical cores):
# base (ecckd-tripleclouds-gpu @ c669b7c) vs maintenance branch
# (nams-gpu-maintainable) for BOTH scheme paths on the same binaries:
#   - ecCKD + Tripleclouds  (frozen benchmark namelist, ecckd-tc-sp-node-34296645)
#   - RRTMG-IFS + McICA ACC (test/common/full_matrix_rrtmg_mcica.nam, derived
#     from the frozen namelist by changing only gas model and solver names)
# Cases per (branch, scheme): CPU logical NPROMA 8/32 (OpenMP, 128 threads),
# GPU NPROMA 32/1024 with and without resident tiles, and the full-shard
# tile-8192 case behind the recorded SP 45.224 ms reference.  Medians over
# 8 process repeats x 10 iterations (recorded protocol, more repeats for
# the launch-bound NPROMA-32 case whose base/maint spread across otherwise
# identical binaries was up to 1.4% in a 5-repeat run).
#
# Base and maint run ADJACENTLY within each (scheme, phase) so that node
# drift affects both trees of a pair nearly equally; running all maint
# runs after all base runs biased the slowest GPU case by ~1%.
#
# Exactness gates enforced by test/common/full_matrix_gate.py:
#   - ecCKD+TC: every GPU output bit-identical to the frozen SP reference
#     (as in the M3 gate); every CPU output bit-identical between maint
#     and base (same build recipe).  The frozen campaign's CPU outputs are
#     recorded, not enforced: that reference was built from 7a21499 with a
#     different CPU build recipe (only its flux/derivative outputs differ;
#     all non-flux variables are exact).
#   - RRTMG+McICA: maint bit-identical to base for every case, rank and
#     repeat (same seed; the M2 gate established unchanged RNG consumption
#     for these solvers).  No frozen McICA reference exists.  Cross-NPROMA
#     equality is NOT expected and not checked: the benchmark drivers
#     restart the McICA seed at one in each model block (faithful IFS
#     emulation), so cpu-nproma-8 and cpu-nproma-32 legitimately sample
#     different cloud fields (observed 44 W/m2 flux_net_lw difference).
#     Within-case repeat determinism IS enforced (--per-case-reference),
#     plus tile-8192 vs the default NPROMA-32 GPU case (same logical
#     blocking, same seeds).
#   - Timing gate: maint/base median ratio <= 0.5% per case (as in M2/M3).
#     Known-noisy rows: the tc tile-8192-resident (~44 ms) and its rrtmg
#     twin flap several percent between runs of IDENTICAL binaries --
#     recorded ratios 1.0046 then 0.9436 in the M-B pair (36659808 /
#     36670219) and 1.0420 in the M-G close-out run (37559870, whose
#     every exactness gate was green).  Precedent: rerun once with
#     unchanged binaries before treating a ratio on these rows as a
#     code-caused slowdown; the cross-run spread is an order of
#     magnitude wider than the threshold.
# No sanitizer pass: no compiled source changed since the M3 gate
# (job 36266610) covered the extracted kernels on this backend.
#
# Submit from the worktree root:  ecsbatch test/common/full_matrix_validate.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
export OMP_STACKSIZE=256M MP_STACK_SIZE=256M PYTHONDONTWRITEBYTECODE=1
root=${SLURM_SUBMIT_DIR:?}
base_tree=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint-base
frozen=/perm/nams/opt/opencode-v2/ecckd-tc-sp-node-34296645
input=/perm/nams/ecrad-cpu-gpu-runtime/build/perf-sp/input-full.nc
mcica_nam=$root/test/common/full_matrix_rrtmg_mcica.nam
mkdir -p "$root/matrix-campaign"; cd "$root/matrix-campaign"
echo "== GPU: $(nvidia-smi --query-gpu=name --format=csv,noheader | sort -u | head -1)"
echo "== CPU: $(lscpu | awk '/Model name/{sub(/^.*: /,""); print; exit}')"

for scheme in tc rrtmg-mcica; do
  if [ "$scheme" = tc ]; then
    nam=$frozen/gpu-nproma-32.nam
    spopts=(--gpu-reference "$frozen")
  else
    nam=$mcica_nam
    spopts=(--record-sp-baseline --per-case-reference)
  fi
  # Main phase: CPU NPROMA 8/32 plus the four default GPU cases; base and
  # maint back to back to cancel node drift within each pair.
  for tree in base maint; do
    build=$base_tree; [ "$tree" = maint ] && build=$root
    echo "== $scheme/$tree main: CPU NPROMA 8/32 + four default GPU cases (SP)"
    python3 "$root/test/benchmark_tripleclouds_node.py" \
      --gpu "$build/build-tc-node-sp/bin/ecrad_ifs_blocked_sp" \
      --cpu "$build/build-cpu-omp-sp/bin/ecrad_ifs_blocked_sp" \
      --config "$nam" --input "$input" \
      --output "$root/matrix-campaign/${tree}-${scheme}-$SLURM_JOB_ID" \
      "${spopts[@]}" --process-repeats 8 \
      --precision sp --gpus 4 --cores 128
  done
  # Full-shard phase: tile 8192, again base/maint adjacent.
  for tree in base maint; do
    build=$base_tree; [ "$tree" = maint ] && build=$root
    if [ "$scheme" = tc ]; then
      echo "== $scheme/$tree tile8192: full-shard tile 8192 (GPU only, vs frozen reference)"
      python3 "$root/test/benchmark_tripleclouds_node.py" \
        --gpu "$build/build-tc-node-sp/bin/ecrad_ifs_blocked_sp" \
        --config "$nam" --input "$input" \
        --output "$root/matrix-campaign/${tree}-${scheme}-tile8192-$SLURM_JOB_ID" \
        --gpu-only --gpu-reference "$frozen" --tiles 8192 --process-repeats 8 \
        --precision sp --gpus 4 --cores 128
    else
      # No frozen McICA reference exists for --gpu-only; run the tile-8192
      # case in a combined run (--record-sp-baseline).  The CPU cases rerun
      # and are ignored when merging medians (first occurrence wins).
      echo "== $scheme/$tree tile8192: full-shard tile 8192 (combined run, no frozen reference)"
      python3 "$root/test/benchmark_tripleclouds_node.py" \
        --gpu "$build/build-tc-node-sp/bin/ecrad_ifs_blocked_sp" \
        --cpu "$build/build-cpu-omp-sp/bin/ecrad_ifs_blocked_sp" \
        --config "$nam" --input "$input" \
        --output "$root/matrix-campaign/${tree}-${scheme}-tile8192-$SLURM_JOB_ID" \
        --record-sp-baseline --per-case-reference --tiles 8192 --process-repeats 8 \
        --precision sp --gpus 4 --cores 128
    fi
  done
done

# OMP-backend Tripleclouds (M-B, C5): maint tree only -- no OMP base tree
# exists, so this family has no base/maint pair and no regression-timing
# gate.  The harness records the first OMP SP baseline and enforces
# within-case repeat determinism (--per-case-reference); the gate script
# cross-checks the OMP GPU outputs against the same-job OpenACC outputs
# at the smoke-validated SP pair tolerance.  Main phase only, and without
# the resident execution-tile cases: the OMP driver's model residency
# follows with the driver milestones, not with the solver derivation.
echo "== omp-tc/maint main: OMP-backend GPU cases (SP, recorded baseline)"
python3 "$root/test/benchmark_tripleclouds_node.py" \
  --gpu "$root/build-tc-node-omp-sp/bin/ecrad_ifs_blocked_sp" \
  --cpu "$root/build-cpu-omp-sp/bin/ecrad_ifs_blocked_sp" \
  --config "$frozen/gpu-nproma-32.nam" --input "$input" \
  --output "$root/matrix-campaign/maint-omp-tc-$SLURM_JOB_ID" \
  --record-sp-baseline --per-case-reference --no-resident --process-repeats 8 \
  --precision sp --gpus 4 --cores 128

echo "== Exactness and timing gate"
PYTHONPATH=$root/test python3 "$root/test/common/full_matrix_gate.py" \
  "$root" "$SLURM_JOB_ID" "$frozen"
echo "== DONE"
