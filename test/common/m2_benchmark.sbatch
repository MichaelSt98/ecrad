#!/usr/bin/env bash
#SBATCH --job-name=ecrad-m2-bench
#SBATCH --qos=dg
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --hint=nomultithread
#SBATCH --gpus-per-task=1
#SBATCH --mem=160000M
#SBATCH --time=00:40:00
#SBATCH --output=m2-gpu-val/bench-%j.log
# Paired base-vs-branch throughput benchmark on one GPU node (milestone gate).
# Both trees are built with the identical recipe (same compiler, flags, arch);
# runs are interleaved with alternating order to cancel node drift, and the
# driver-reported "Columns/s" metric (nrepeat loop only, setup/output excluded)
# is compared on medians.  Per the plan gates, regression tolerance is 0.5%.
#
# Environment overrides: BACKEND=acc|omp (default acc), ROUNDS, NREPEAT,
# REG_TOL.
#
# Submit from the worktree root:
#   ecsbatch --export=ALL,BACKEND=acc test/common/m2_benchmark.sbatch
set -euo pipefail
module load nvidia/24.5 netcdf4 python3
ulimit -s unlimited
root=${SLURM_SUBMIT_DIR:?}
base=/etc/ecmwf/nfs/dh2_perm_a/nams/ecrad-gpu-maint-base
backend=${BACKEND:-acc}
rounds=${ROUNDS:-5}
nrepeat=${NREPEAT:-101}
reg_tol=${REG_TOL:-0.005}
mkdir -p "$root/m2-gpu-val"
cd "$root/m2-gpu-val"
ln -sfn "$root/data" data
py=python3

echo "== GPU: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1)"
echo "== backend=$backend rounds=$rounds nrepeat=$nrepeat reg_tol=$reg_tol"

# Benchmark config: the meridian mcica_acc configuration (known-good for the
# small test input on both backends and precisions) with more repeats for
# timing SNR and two warmup iterations.  The blocked/parallel path is already
# configured in this namelist (do_parallel, nblocksize=15).
sed -e 's/^nrepeat                 = 1,/nrepeat                 = '"${nrepeat}"',\nnwarmup                 = 2,/' \
    "$root/build-cpu/test/ifs.sp/config_mcica_acc_net.nam" > m2-bench.nam
input=$root/test/ifs/ecrad_meridian.nc

samples=""
missing=0
for prec in sp dp; do
  bin_m2=$root/build-gpu-$backend/bin/ecrad_${prec}
  bin_base=$base/build-gpu-$backend/bin/ecrad_${prec}
  for b in "$bin_m2" "$bin_base"; do
    [ -x "$b" ] || { echo "MISSING binary $b (build the $backend tree of that worktree first)"; missing=1; }
  done
  [ "$missing" = 0 ] || continue

  for round in $(seq 1 "$rounds"); do
    if [ $((round % 2)) = 1 ]; then order="base m2"; else order="m2 base"; fi
    for tree in $order; do
      bin=$root/build-gpu-$backend/bin/ecrad_${prec}
      [ "$tree" = base ] && bin=$base/build-gpu-$backend/bin/ecrad_${prec}
      log=bench_${backend}_${prec}_${tree}_r${round}.txt
      out=bench_${backend}_${prec}_${tree}_r${round}.nc
      t0=$(date +%s.%N)
      if ! "$bin" m2-bench.nam "$input" "$out" > "$log" 2>&1; then
        echo "RUN FAILED $tree/$prec round $round:"; tail -5 "$log"; exit 1
      fi
      t1=$(date +%s.%N)
      wall=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.3f", b-a}')
      # ACC builds define NO_OPENMP and print no driver timing lines; the
      # driver-reported metrics are therefore optional extras, and the paired
      # comparison always uses external wall time (identical invocation on
      # both sides, high nrepeat amortises setup).
      cols=$(grep -oE '^Columns/s : [0-9]+' "$log" | tail -1 | grep -oE '[0-9]+$' || true)
      pull=$(grep -oE 'including data offload and pull-back: *[0-9.]+' "$log" | tail -1 | grep -oE '[0-9.]+' || true)
      echo "round $round $backend/$prec $tree: wall ${wall} s${cols:+, ${cols} cols/s}${pull:+, offload+pullback ${pull} s}"
      samples="$samples$backend $prec $tree $round $wall ${cols:--} ${pull:--}\n"
    done
  done
done

if [ "$missing" = 1 ]; then echo "== SKIPPED (missing binaries)"; exit 2; fi

echo "== Summary"
printf "$samples" > bench_${backend}_samples.txt
$py - "$backend" "$reg_tol" <<'EOF'
import json, statistics, sys
backend, reg_tol = sys.argv[1], float(sys.argv[2])
rows = [l.split() for l in open(f"bench_{backend}_samples.txt") if l.strip()]
result = {"backend": backend, "metric": "wall_s_per_run", "rounds": {}}
verdict = "PASS"
for prec in ("sp", "dp"):
    per = {"base": [], "m2": []}
    for r in rows:
        if r[1] == prec:
            per[r[2]].append(float(r[4]))
            result["rounds"].setdefault(prec, {}).setdefault(r[2], []).append(float(r[4]))
    mb, mm = statistics.median(per["base"]), statistics.median(per["m2"])
    ratio = mm / mb
    line = f"  {backend}/{prec}: base {mb:.3f} s/run, m2 {mm:.3f} s/run, ratio {ratio:.4f}"
    print(line)
    result[prec] = {"base_median": mb, "m2_median": mm, "ratio": ratio,
                    "base_samples": per["base"], "m2_samples": per["m2"]}
    if ratio > 1.0 + reg_tol:
        verdict = "FAIL"
        line += f"  <-- regression beyond {reg_tol:.1%}"
        print(line)
json.dump(result, open(f"bench_{backend}_result.json", "w"), indent=1)
print(f"== VERDICT ({backend}): {verdict} (tolerance {reg_tol:.1%} on wall-time medians)")
sys.exit(0 if verdict == "PASS" else 1)
EOF
