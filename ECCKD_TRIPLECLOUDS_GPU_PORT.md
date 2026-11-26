# ecCKD + Tripleclouds accelerator port: working notes

## Status

The current implementation is a **hybrid baseline**, not a full GPU port.
The OpenACC interface routes ecCKD absorption and general-cloud optical
property accumulation through the GPU but retains host preparation and
source/scaling calculations. Both Tripleclouds solvers execute on the host.
The hybrid integration computes Tripleclouds region fractions and
optical-depth scalings on the device before copying them back to the host.
The explicit transfers are a correctness bridge, not a performance solution.

Completed milestones:

- `7db370a`: add ecCKD/Tripleclouds tests for band-indexed cloud and aerosol
  optics and for longwave absorption without cloud scattering.
- `656a1b1`: stage host computations in the accelerator pipeline and forward
  the accelerator flag to ecCKD gas-unit conversion.
- `71abbfa`: synchronize solar zenith angle and seeds for host McICA fallback.

## Validation so far

- NVHPC 24.5, OpenACC, NVIDIA A100, single and double precision, standalone
  replacements for FIAT, FIELD_API disabled, host OpenMP disabled,
  `ENABLE_BITIDENTITY_TESTING=ON`.
- 96 selected GPU-build CTest tests passed, covering ecCKD/Tripleclouds,
  ecCKD/McICA, default RRTMG/McICA, RRTMG/Tripleclouds, no aerosol,
  absorption-only cloud optics, per-band optics, accelerator gas metadata
  and flux range tests. This includes available reference and driver
  comparisons, with their existing tolerances.
- 64 selected CPU-build tests passed across both precisions for the relevant
  Tripleclouds and cloud-optics configurations.
- The in-progress OpenACC ecCKD table lifecycle passed 98 selected A100
  tests, including two new device tests checking nested tables and repeated
  create/delete. Absorption and Planck calculations are still host-side in
  the production path.
- A separate OpenACC Planck interpolation kernel passes a synthetic exact
  comparison with the host routine in both precisions, including interpolation
  and low/high-temperature extrapolation. It is not yet used in production.
- An experimental OpenACC absorption/Rayleigh kernel passes synthetic
  comparisons against the host routine in both precisions for all four
  concentration-dependence modes, varied lookup tables, optional scaling,
  zero concentration and non-unit starting columns. A real-table test passes
  for the default SW and LW ecCKD models in both precisions. On the A100,
  maximum absolute optical-depth errors in the double-precision test were
  1.14e-13 (SW) and 1.42e-13 (LW); both single-precision maxima were zero.
- The OpenACC production interface with the new absorption kernel passed
  98 selected A100 tests, including ecCKD/Tripleclouds and ecCKD/McICA
  reference and driver comparisons. It currently stages results back to
  the host for remaining optics work and then back to the device; it is not
  a performance endpoint.
- General cloud optics coefficient tables and the accumulation kernel are
  integrated into the OpenACC path. 102 selected A100 tests passed, including
  repeated table create/delete and scattering/absorption-only device tests.
  Water-path preparation and final scaling remain host-side with transfers.
- The Tripleclouds region integration passed 104 selected A100
  tests in both precisions, including isolated gamma and lognormal region
  comparisons and end-to-end reference comparisons. A separate test of its
  data-region pattern passed with initially unmapped input arrays; direct
  host-only solver calls have not been tested. Overlap and both
  radiative-transfer solvers remain host-side.
- A separate NVHPC 24.5 CPU-only release build passed 92 selected regression
  and reference-comparison tests across both precisions.
- The full A100 CTest run on `a69ee1f` failed 26 of 216 tests: SPARTACUS
  executions (including CUDA illegal-address failures in RRTMG runs and
  ecCKD/SPARTACUS failures) and cloudless numerical comparisons. These were
  outside the earlier selected subset. A same-configuration A100 run of
  pre-port baseline `5586411` reproduced 22 of those failures. Four
  ecCKD/SPARTACUS IFS and blocked-IFS executions (both precisions) passed
  there but initially failed on this branch with host-created cloud-size
  fields absent from the device. With the synchronization fix, all four
  executions pass again; a device test also checks mapped and unmapped
  cloud-size fields in both precisions. The baseline ecCKD/SPARTACUS
  comparisons are documented as not currently correct, so these results
  do not establish scientific agreement for SPARTACUS. The selected CPU
  regression was rerun after the fix and passed 92/92 tests.
- OpenMP offload, multiple simultaneous host threads, reversed vertical input,
  additional compiler families and performance have not been validated.

The branch is not production-ready: full-array transfers in the hybrid bridge
need particular scrutiny for simultaneous calls on shared objects.

## Next milestones

1. Port the remaining ecCKD calculations and verify intermediate optical properties against
   the hybrid implementation, both precisions and relevant gas modes.
2. Port general cloud optics, including its coefficient data lifecycle and
   scattering, absorption-only, per-band and per-g-point paths.
3. Port Tripleclouds region/overlap preparation and LW/SW solvers, including
   clear-sky and spectral diagnostics and LW derivatives.
4. Remove unnecessary staging, test partial blocks, non-unit starting
   columns and concurrency, compare against CPU, and profile end to end.

For each milestone retain the CPU implementation and numerical tolerances,
and update this document with tests, limitations and any discrepancies.
