# TODO: stable shortwave clear-region optics

The OpenACC Tripleclouds clear-region calculation is enabled in both
precisions. Its single-precision direct-beam terms are numerically sensitive:
the current CPU and GPU implementations can differ substantially for thin
layers near `1-(k*mu0)**2 = 0`. This is a known accepted deviation during
the port, not a validated numerical fix.

## Reproducer and evidence

With NVHPC 24.5 on A100, the optimized SP GPU path exceeded the existing
0.002 W m-2 per-band driver comparison threshold by reaching 0.0020752
W m-2. Corrected `-O0` and GPU no-FMA runs each reached 0.00390625 W m-2.
These are standalone-versus-IFS driver comparisons, not isolated GPU error.
Direct CPU/GPU broadband SW differences reached 0.00971 W m-2 in the
per-band case. Thresholds have not been changed.

For a captured standalone layer, `mu0=0.70560199022293091`,
`od=0.00030228283139877021`, `ssa=0.38877150416374207` and
`g=0.27947169542312622`, the CPU returned zero after clamping and the
GPU returned 2.544719e-4 for direct-to-diffuse transmittance. Evaluating
the same equations at high precision gives approximately 7.61086819e-5.
See `test/ifs/two_stream_reference.py` for the reference calculation.

The 2026-11-27 block-wide SW dispatch/diagnostics change retains the same
two-stream expressions; it is not a stability fix. Its A100 DP/SP regression
(job 34182332) retained the two 0.0020752 W m-2 driver failures. Direct saved
CPU/GPU clear-net-SW differences reached 0.0107421875 W m-2 in SP across
ecCKD/Tripleclouds and RRTMG/Tripleclouds tests, consistent with the preceding
hybrid path. Thresholds and reference files remain unchanged.

The subsequent device diagnostic-packing change also leaves arithmetic
unchanged. A100 job 34209651 passes 76/78 of the established GPU selection,
with the same two 0.0020752 W m-2 SP failures. Full-node DP saved outputs are
identical to the preceding GPU milestone in all 16 first-group shard files
(ordinary/resident NPROMA 32/1024; job 34209862). This is not a stability fix.

Resident ecCKD optical outputs likewise retain both accepted SP failures
(34225043), pass all 42 resident DP/SP blocking cases, and leave the saved
DP/SP blocking baselines identical. Full-node DP shard outputs are unchanged
from the packing milestone (34224983). No expressions or tolerances changed.

Resident Planck packing/scattering retains the same two SP exceptions
(34227961: 78/80 selected tests and 42/42 blocking cases). Saved DP/SP
blocking baselines remain identical to the preceding ecCKD residency milestone.

The LW adding lane-mapping change retains these same SP exceptions
(34230025); all 42 blocking cases and saved DP/SP baselines are unchanged.

General-cloud device preparation/scaling also retains the two accepted
0.0020752 W m-2 failures (34233683: 80/82 selected tests, 42/42 blocking);
saved DP/SP blocking baselines are identical to the prior GPU milestone.

Removing the unused host gas-array download retains the same exceptions
(34236824: 80/82 selected tests, 42/42 blocking) and identical saved DP/SP
baselines; the stale-host gas input test also passes.

Device temperature preparation retains the same two exceptions and identical
saved DP/SP baselines (34239959: 80/82 selected tests, 42/42 blocking).
Stale-host thermodynamics/albedo tests pass without relaxing comparisons.

The clean-source full-node confirmation and repeat (34241134 / 34245180,
source `061bb53`) retain maximum saved DP CPU/GPU error 3.72187e-7 W m-2.
Achieving performance parity does not resolve the accepted SP instability;
its opt-in numerical investigation remains separate.

The first SP full-node baseline (34296645, frozen GPU source `7a21499`)
reports CPU/GPU flux differences separately from DP benchmark gates. Its
largest saved-field error is 0.0009460449 W m-2 in clear-net LW. Existing
scientific thresholds/exceptions are unchanged; later performance candidates
must also reproduce the frozen SP GPU outputs using strict saved-output checks.

The device-cloud-flag milestone (34350429) reaches 1.707x SP CPU/GPU speedup
on the benchmark, with frozen SP GPU fields identical and the same inherent
CPU/GPU maximum above. Regression 34348284 retains the two accepted SP
exceptions; large DP/SP batch-edge checks 34348791 have zero differences.
These layout/residency changes do not fix the separate shortwave instability.

## Work remaining

- [ ] Derive a stable expression for thin layers and the removable limit
  as `k*mu0` approaches one; assess error across the transition.
- [ ] Determine the correct behavior when the existing lower bound on
  `k**2` is active: the modified equations do not necessarily have the
  same removable limit.
- [ ] Add reference tests around both singularity and safeguard, including
  optically thin/thick, zero-scattering and conservative-scattering cases.
- [ ] Implement the new formulation as an explicit opt-in, consistently
  in the CPU and GPU clear-region paths, with the current behavior default.
- [ ] Compare both precisions and all affected drivers with existing
  thresholds and quantify scientific changes versus the original CPU.
- [ ] Benchmark the option and document its scope and limitations.

Do not silently loosen regression tolerances or regard this TODO as done
merely because the offload executes.
