#!/usr/bin/env python3
"""Exactness and timing gate for the full-matrix campaign (base vs maint).

Run by test/common/full_matrix_validate.sbatch on the benchmark node, or
offline against a completed campaign's output directories:

    PYTHONPATH=test python3 test/common/full_matrix_gate.py \
        <worktree-root> <job-id> <frozen-reference-dir>

Enforced:
  - ecCKD+TC GPU outputs bit-identical to the frozen SP reference
    (per case, group, rank; recorded by the harness as frozen_gpu_errors).
  - ecCKD+TC CPU outputs bit-identical between maint and base (same build
    recipe on both sides).  The frozen campaign's CPU outputs are NOT
    enforced: that reference was built from 7a21499 with a different CPU
    build recipe, so its flux arithmetic differs at build level; recorded
    instead.
  - RRTMG+McICA: maint bit-identical to base for every case, rank and
    repeat, plus execution-tile invariance (tile-8192 vs the default
    NPROMA-32 GPU case; same logical blocking => same per-block seeds).
    Cross-NPROMA equality is NOT expected: the benchmark drivers restart
    the McICA seed at one in each model block (faithful IFS emulation),
    so cpu-nproma-8 and cpu-nproma-32 legitimately sample different cloud
    fields (observed 44 W/m2 flux_net_lw difference).
  - M-B OMP-TC (maint only, no base exists): CPU cases bit-identical to the
    maint-tc CPU cases (same CPU binary); every GPU case cross-checked
    against the same-job OpenACC outputs at the smoke-validated SP pair
    tolerance (observed maxima 1.22e-4 flux / 1.9e-6 rest; gates 1e-3 / 1e-5);
    repeat-determinism bit-exact.  Main phase only: OMP tile residency
    follows with the driver milestones.  Timing reported informationally
    (no OMP base to ratio against).
  - Timing: maint/base median ratio <= 0.5% per case.
"""
import json
import sys

from benchmark_tripleclouds_node import compare

TREES = ("base", "maint")
SCHEMES = ("tc", "rrtmg-mcica")
SHORT = {"cpu-nproma-8": "CPU8", "cpu-nproma-32": "CPU32",
         "gpu-nproma-32": "GPU-32",
         "gpu-nproma-32-tile-1024-resident": "GPU-32-tiled",
         "gpu-nproma-1024": "GPU-1024",
         "gpu-nproma-1024-tile-1024-resident": "GPU-1024-tiled",
         "gpu-nproma-32-tile-8192-resident": "full-shard"}


def check_zero(errors, what):
    bad = {var: val for var, val in errors.items() if val != 0.0}
    if bad:
        raise SystemExit(f"NONZERO {what}: {bad}")
    print(f"   exact: {what}")


def compare_tol(reference, candidate, flux_tol, other_tol, what):
    """Cross-backend SP comparison with per-family tolerances.

    The harness compare() enforces the recorded per-variable benchmark
    limits, which are calibrated for the ACC backend's GPU-vs-CPU SP
    differences.  OMP-vs-ACC needs the smoke-validated pair levels
    instead: flux/derivative variables at flux_tol, everything else at
    other_tol.  Returns the per-variable maxima for the evidence record.
    """
    import netCDF4
    import numpy as np

    maxima = {}
    with netCDF4.Dataset(reference) as ref, netCDF4.Dataset(candidate) as cand:
        if set(ref.variables) != set(cand.variables):
            raise SystemExit(f"VARIABLES DIFFER: {what}")
        for name, var in ref.variables.items():
            if not np.issubdtype(var.dtype, np.number):
                continue
            a = np.ma.asarray(var[:])
            b = np.ma.asarray(cand[name][:])
            if a.shape != b.shape or not np.array_equal(
                    np.ma.getmaskarray(a), np.ma.getmaskarray(b)):
                raise SystemExit(f"SHAPE OR MASK {name}: {what}")
            d = float(np.abs(np.ma.getdata(a).astype("f8")
                             - np.ma.getdata(b).astype("f8")).max()) if a.size else 0.0
            maxima[name] = d
            limit = flux_tol if ("flux" in name or "derivative" in name) else other_tol
            if d > limit:
                raise SystemExit(f"TOLERANCE {what}: {name} {d:.3g} > {limit:g}")
    print(f"   within tolerance: {what} (max {max(maxima.values(), default=0.0):.3g})")
    return maxima


def medians(root, job, tree, scheme, tile_ok=True):
    """Median per case; CPU labels from tile8192 runs are ignored."""
    out = {}
    for suffix in ("", "-tile8192"):
        if suffix and not tile_ok:
            continue
        r = json.load(open(f"{root}/matrix-campaign/{tree}-{scheme}{suffix}-{job}/results.json"))
        for label, case in r["cases"].items():
            if suffix and label.startswith("cpu"):
                continue
            out[label] = case["median_seconds"]
    return out


def main():
    root, job, frozen = sys.argv[1:4]
    summary = {"job": job, "schemes": {}, "recorded": {}}

    # 1) ecCKD+TC GPU outputs vs the frozen reference (recorded by harness).
    n = 0
    for tree in TREES:
        for suffix in ("", "-tile8192"):
            r = json.load(open(f"{root}/matrix-campaign/{tree}-tc{suffix}-{job}/results.json"))
            for label, case in r["cases"].items():
                for gi, group in enumerate(case["groups"]):
                    for rank, errs in enumerate(group.get("frozen_gpu_errors", [])):
                        check_zero(errs, f"tc {tree} {label} g{gi} r{rank} vs frozen")
                        n += 1
    print(f"   tc gpu vs frozen: {n} comparisons exact")

    # 2) ecCKD+TC CPU vs frozen CPU reference: RECORDED, not enforced (the
    #    frozen CPU binary was built from 7a21499 with a different recipe).
    rec = {}
    for tree in TREES:
        for label in ("cpu-nproma-8", "cpu-nproma-32"):
            errs = compare(f"{frozen}/{label}-p0-r0.nc",
                           [f"{root}/matrix-campaign/{tree}-tc-{job}/{label}-p0-r0.nc"],
                           enforce_flux_tolerances=False)
            differing = {k: v for k, v in errs.items() if v}
            rec[f"{tree} {label}"] = errs
            print(f"   recorded: tc {tree} {label} vs frozen cpu: "
                  f"{len(differing)} differing vars"
                  + (f", max {max(differing.values()):.5f}" if differing else ""))
    summary["recorded"]["tc_cpu_vs_frozen"] = rec

    # 3) ecCKD+TC CPU: maint bit-identical to base.
    for label in ("cpu-nproma-8", "cpu-nproma-32"):
        for rep in range(5):
            check_zero(compare(
                f"{root}/matrix-campaign/base-tc-{job}/{label}-p{rep}-r0.nc",
                [f"{root}/matrix-campaign/maint-tc-{job}/{label}-p{rep}-r0.nc"]),
                f"tc {label} rep{rep} maint vs base")

    # 4) RRTMG+McICA: maint bit-identical to base for every case/rank/repeat.
    for suffix in ("", "-tile8192"):
        bdir = f"{root}/matrix-campaign/base-rrtmg-mcica{suffix}-{job}"
        mdir = f"{root}/matrix-campaign/maint-rrtmg-mcica{suffix}-{job}"
        for label in json.load(open(f"{bdir}/results.json"))["cases"]:
            ranks = 4 if label.startswith("gpu") else 1
            for rep in range(5):
                for rank in range(ranks):
                    check_zero(compare(f"{bdir}/{label}-p{rep}-r{rank}.nc",
                                       [f"{mdir}/{label}-p{rep}-r{rank}.nc"]),
                               f"rrtmg-mcica {label} p{rep} r{rank} maint vs base")

    # 5) RRTMG+McICA execution-tile invariance (same logical NPROMA-32
    #    blocking => same per-block seeds => identical sampled fields).
    for tree in TREES:
        for rank in range(4):
            check_zero(compare(
                f"{root}/matrix-campaign/{tree}-rrtmg-mcica-{job}/gpu-nproma-32-p0-r{rank}.nc",
                [f"{root}/matrix-campaign/{tree}-rrtmg-mcica-tile8192-{job}"
                 f"/gpu-nproma-32-tile-8192-resident-p0-r{rank}.nc"]),
                f"rrtmg-mcica {tree} tile-8192 r{rank} vs nproma-32 r{rank}")

    # 5b) M-B OMP-TC (maint only -- no OMP base tree exists).  CPU cases use
    #     the identical CPU binary as maint-tc, so they must be bit-identical;
    #     GPU cases are cross-checked against the same-job OpenACC outputs at
    #     the smoke-validated SP pair tolerance; tile-8192 invariance must be
    #     bit-exact as for the deterministic solver.
    omp_rec = {}
    for label in ("cpu-nproma-8", "cpu-nproma-32"):
        for rep in range(5):
            check_zero(compare(
                f"{root}/matrix-campaign/maint-tc-{job}/{label}-p{rep}-r0.nc",
                [f"{root}/matrix-campaign/maint-omp-tc-{job}/{label}-p{rep}-r0.nc"]),
                f"omp-tc {label} p{rep} cpu vs maint-tc")
    omp_gpu_labels = [c for c in json.load(
        open(f"{root}/matrix-campaign/maint-omp-tc-{job}/results.json"))["cases"]
        if c.startswith("gpu")]
    for label in omp_gpu_labels:
        for rep in range(5):
            for rank in range(4):
                maxima = compare_tol(
                    f"{root}/matrix-campaign/maint-tc-{job}/{label}-p{rep}-r{rank}.nc",
                    f"{root}/matrix-campaign/maint-omp-tc-{job}/{label}-p{rep}-r{rank}.nc",
                    1e-3, 1e-5, f"omp-tc {label} p{rep} r{rank} vs maint-tc (ACC)")
                omp_rec[f"{label}-p{rep}-r{rank}"] = max(maxima.values(), default=0.0)
    for rank in range(4):
        check_zero(compare(
            f"{root}/matrix-campaign/maint-omp-tc-{job}/gpu-nproma-32-p0-r{rank}.nc",
            [f"{root}/matrix-campaign/maint-omp-tc-{job}/gpu-nproma-32-p1-r{rank}.nc"]),
            f"omp-tc nproma-32 repeat-determinism r{rank}")
    summary["recorded"]["omp_tc_gpu_vs_acc_max"] = omp_rec

    # 6) Timing table and the 0.5% ratio gate.
    cols = list(SHORT)
    print("== Full-matrix medians (ms; SP, 16960 columns)")
    print("  " + f"{'scheme/tree':<24}" + "".join(f"{c:>14}" for c in cols)
          + f"{'best vs CPU8':>14}")
    fail = False
    for scheme in SCHEMES:
        per_tree = {tree: medians(root, job, tree, scheme) for tree in TREES}
        for tree in TREES:
            d = per_tree[tree]
            row = f"  {scheme + ' ' + tree:<24}"
            for c in cols:
                row += (f"{d[c]*1e3:>14.2f}" if c in d else f"{'--':>14}")
            best = min(d[c] for c in cols if c.startswith("gpu") and c in d)
            row += f"{d['cpu-nproma-8']/best:>13.2f}x"
            print(row)
        if scheme == "tc":
            # Informational: the OMP backend has no base tree to ratio
            # against, so its medians are recorded, not gated.  Main phase
            # only -- OMP tile residency follows with the driver milestones.
            d = medians(root, job, "maint-omp", "tc", tile_ok=False)
            row = f"  {'tc omp (recorded)':<24}"
            for c in cols:
                row += (f"{d[c]*1e3:>14.2f}" if c in d else f"{'--':>14}")
            best = min(d[c] for c in cols if c.startswith("gpu") and c in d)
            row += f"{d['cpu-nproma-8']/best:>13.2f}x"
            print(row)
            summary["recorded"]["omp_tc_medians_s"] = d
        ratios = {}
        for c in cols:
            b, m = per_tree["base"].get(c), per_tree["maint"].get(c)
            if b is None or m is None:
                continue
            ratio = m / b
            ratios[c] = {"base_s": b, "maint_s": m, "ratio": ratio}
            ok = ratio <= 1.005
            fail |= not ok
            print(f"  ratio {scheme:<12} {c:<36} {ratio:.4f} "
                  + ("PASS" if ok else "FAIL (>0.5%)"))
        summary["schemes"][scheme] = ratios
    with open(f"{root}/matrix-campaign/gate-{job}-summary.json", "w") as fh:
        json.dump(summary, fh, indent=2)
    if fail:
        raise SystemExit("GATE FAILED: resolved slowdown")
    print("   gate: PASS (no case above 1.005)")


if __name__ == "__main__":
    main()
