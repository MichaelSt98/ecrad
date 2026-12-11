# NVIDIA/OpenMP regression checkpoint

Keep this path separate from NVIDIA/OpenACC delivery. Start from the
shared execution boundary and use the AMD-tested OpenMP work as a
donor, not as evidence that the same directives and mappings work in
NVHPC. Preserve the native driver and a build without device libraries.

## Reproduce the full-spectrum control first

Use the exact donor-generated, manual and Loki-wrapped band-3 sources
and controlled RRTMG/McICA namelist/input from A100 job 38245001.
The manual source was from `0d0cb714` (SHA-256
`4c516ba3758c10501d239f9e8635f6c7a621d879337fde7e7e02e72b54934b9d`).
The archived local provenance and outputs are under
`ecrad-convergence-work/results/loki-rrtm3/`; use their matching source
and build records rather than today's moving donor tips.

Use separate NVHPC builds for the three source variants on the same
allocation. Select OpenMP (not ACC) using the checked-out donor's CMake
options. Check `-mp=gpu` at both compile and link, the actual GPU
architecture, and equivalent SP/DP floating-point and input controls.
Run with `OMP_TARGET_OFFLOAD=MANDATORY` and trace CUDA launches in
Nsight Systems. Run only a full-spectrum case at first; the old
shortwave-only gas control aborted before comparable output existed.

Job 38245001 ran all six cases: manual and Loki were exact in all 13
fields; the donor-generated case differed in 11 fields. Maximum
clear-sky direct SW differences were 4.2204 W m⁻² SP and 15.7624 W m⁻²
DP. This is a failure, not an accepted tolerance or evidence of
Loki-specific numerical error.

## One diagnostic and decision

1. Instrument the same small full-spectrum case to read the band's
   raw optical depths and Planck fractions on-device immediately
   after gas optics, then capture the host arrays after the normal
   copy-back. Record active column bounds, band/g-point order, and
   the block/tropopause metadata. Cover both precisions and the tail.
2. Verify each instrumented run produces the same 13 saved fields as
   its uninstrumented counterpart. Ensure the probe actually reads
   device-current data without replacing the normal update; stop if
   that control fails.
3. If the raw device buffers already differ, look at generated kernel
   arguments, loop/data shape and arithmetic lowering. If only the
   host buffers differ, inspect mapping and update extents/lifetimes.
   Keep a donor-only rewrap as a follow-up if the raw comparison
   cannot distinguish those boundaries.

Once resolved, retain SP/DP real-device tests at ordinary and partial
layouts and recheck same-mode outputs after importing AMD changes. Do
not use the A100 results as AMD device or performance qualification.
