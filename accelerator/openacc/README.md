# Experimental private NVIDIA/OpenACC IFS driver

The initial delivery reference is the manual RRTMG/McICA path from donor
`66c348f3dbaf2224d834816ad5d29af565b5f2be`, projected onto upstream
`16cdc96755b0c303b7fe8b76b647ee772314e4b6`. The checked-in private sources
are the changed/added files from that projection needed by the flat
driver, without the donor's generated CPU wrappers, OpenMP offload or
standalone/blocked GPU drivers. `sources.cmake` names unchanged shared
sources explicitly. No Git donor checkout, staging script, or Loki is
required to configure this target.

Stack freshness: this review stack is based on upstream `16cdc967` through
the region branch `7742402c`. At preparation, `origin/main` was `9b938af4`,
nine commits ahead of `16cdc967`; this stack has not been validated on that
newer main and should be rechecked when transplanted.

The image is deliberately isolated while we qualify the port: it
compiles private Fortran objects and `.mod` files per precision, with
only `ecrad_private_acc_run_mode` exported. There is no shared Fortran
state between native and OpenACC. Review substitutions against the
manual reference before consolidating the copied sources. The dummy
profiling implementation is private to the OpenACC image; the native
FIAT, FIELD_API and OpenMP options are unaffected. This is not a public
library or installed driver.

Configure on Linux with NVHPC, CMake 3.25 or newer (Ninja was used for
validation), and compiler-compatible NetCDF Fortran:

```sh
cmake -S . -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DECRAD_ENABLE_PRIVATE_OPENACC=ON -DECRAD_PRIVATE_OPENACC_ARCH=cc80 \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_BITIDENTITY_TESTING=ON \
  -DECRAD_Fortran_FLAGS='-O3 -Mrecursive'
cmake --build "$build" --parallel 8 \
  --target ecrad_ifs_select_sp ecrad_ifs_select_dp ecrad_ifs_sp ecrad_ifs_dp
```

Set the architecture for the allocated NVIDIA device (`cc80` for A100).
The selector accepts the ordinary `<namelist> <input.nc> <output.nc>`
arguments and selects `ECRAD_IFS_EXECUTION=native` (default), `acc-host`
or `device` before setup. Use `McICA` in the native reference namelist,
and `McICA ACC` in the matched accelerator namelist. The selector
links the OpenACC runtime; GPU-hidden native/host execution is not a
test that the loader can operate without that runtime. For a build
with no GPU runtime at all, leave `ECRAD_ENABLE_PRIVATE_OPENACC=OFF`
and use the ordinary native targets.

The private `acc-host` and `device` paths accept RRTMG-IFS and
McICA ACC in both wavebands, with LW, SW, clear-sky and direct-SW
diagnostics enabled. They reject other settings before radiation
setup rather than silently falling back or accessing missing arrays.
This does not restrict namelists on the `native` path.
Run `bash accelerator/openacc/test-config.sh "$build/bin" "$out"`
for the hidden-GPU guard test. Pass `device` as the third argument
on an allocated GPU to check the same rejection path on the device run.

## Private Tripleclouds region component

The private radiation archive also builds cloud-mask and three-region routines
derived from donor `1bd375f989d292ad35f36ef691281a63e2b605af`. No current
shared-image entry references them, so the linker may omit them from that
image. They are not wired into either selector mode and do not enable
ecCKD/Tripleclouds execution.
Their arrays must already be mapped, and callers must wait for queue 1
before using the results on the host or on another queue.

To build the opt-in device comparison against the native region calculation,
add `-DENABLE_TESTS=ON -DECRAD_PRIVATE_OPENACC_REGIONS_TEST=ON` to the
configuration above, then build `ecrad_acc_tripleclouds_regions_{sp,dp}`
and `ecrad_acc_tripleclouds_regions_aba_{sp,dp}`. On an allocated NVIDIA
device run:

```sh
ctest --test-dir "$build" --output-on-failure -R '^ecrad_acc_tripleclouds_regions_'
```

The test requires actual device execution. It covers lognormal and gamma
regions, non-one-based active bounds, cloud masks and optional cloud tops.
The A–B–A test refreshes mapped fraction and variability inputs, checks
native references and inactive padding for both routines, and verifies
stale-input, padding-corruption and nonfinite negative controls. Each test
requires named launches of both kernels. The original test writes
`device-snapshot.bin` in a separate per-precision build directory. This is
component evidence, not a full solver, offline-driver, lifecycle or
scientific qualification.

## Private ecCKD table component

The private archive also contains Planck and incoming-solar table kernels
derived from the ecCKD host implementation by Robin Hogan and the OpenACC
work of Michael Staneker (donor commits `336ab26c` and `5eb7ebaf`, in
`1bd375f9`). They have no selector or solver dispatch and do not enable
ecCKD execution. The linker may omit the unused routines from the shared
image. They take private-image `ckd_model_type` objects, never native
modules or objects.
The private solar kernel requires an explicit multiplier; unlike the host
method it does not provide an omitted-multiplier interface.

Callers must map the model first, then attach its allocated Planck table or
solar irradiance table, and the solar-cycle amplitude table when needed.
They must map input/output arrays, update changed coefficients and inputs,
order operations on queue 1, and wait before host use or deletion. The
component does not implement coefficient ownership, refresh, reallocation,
concurrent access or teardown for production callers. A nonzero solar-cycle
multiplier without amplitude data aborts, as in the host implementation.
Unlike the host's no-argument abort under NVHPC, this private guard requests
the message-bearing abort path so that the process exits with failure status.

Add `-DENABLE_TESTS=ON -DECRAD_PRIVATE_OPENACC_TABLES_TEST=ON` and build
`ecrad_acc_ecckd_tables_sp` and `ecrad_acc_ecckd_tables_dp`. On an allocated
NVIDIA device, run:

```sh
ctest --test-dir "$build" --output-on-failure -R '^ecrad_acc_ecckd_tables_'
```

The opt-in tests require Python 3 and `ncdump`. CTest runs the normal device
test with NVIDIA tracing and fails unless both named table kernels and both
solar branches launch. A separate normal-mode forced-host test must reject
execution without CUDA launches. The validator reads the `g_point` dimensions
independently from the actual coefficient fixtures with `ncdump`, checks
active counts and record consistency, and rejects missing run/launch evidence.
Device logs and validated JSON are saved under each precision's `tables-test`
build directory; preserve them when archiving a run.

The device test requires actual device execution and compares finite results
against host calculations using repository LW/SW coefficient files, including
non-unit output ranges, interpolation/extrapolation, refresh, and optional
synthetic solar-cycle amplitudes. An additional A-B-A sequence changes only
the amplitude in one mapping, checks that B changes the output, verifies
bit-identical restored A, and requires deliberate stale-B and stale-A
comparisons to fail. Separate same-mapping A-B-A sequences do the same for
the Planck table and mean solar table without changing other inputs.
Zero and 999 K are inside the active range, with sentinel padding on each
side. Inactive sentinels are checked exactly in every case.
Active elements are checked individually against
`32*epsilon*max(abs(reference),1e-8)` in output units. The test emits
`TABLE_METRIC` CSV records to stdout: case, precision bits, active element
count, maximum absolute error, maximum elementwise scaled error, maximum
absolute reference, maximum absolute device value, tolerance and scale floor.
Preserve stdout per precision to reconstruct these maxima; validate a log with
`python3 test/ifs/private_ecckd_tables_metrics.py sp <sp-log> --lw-ng <n> --sw-ng <n>`
(or `dp`). The `*_stale_b` and `*_stale_a` records are expected mismatches
and must not be included in the positive-case accuracy maxima.
Successful cases have finite inputs, outputs and metrics. The
`metrics-self-test` runs comparison, NaN and sentinel controls on the host,
without relaxing the device requirement for the normal test.
The missing-cycle test checks both failure status and the expected diagnostic.
These tests are component evidence only;
they do not establish end-to-end ecCKD, production mapping ownership, or
coupled-driver correctness. For qualification also capture launch traces for
both kernels in each precision; a completed build is not a GPU test.

Initial correctness gates: compare native to upstream native and each
accelerator mode to its same-mode manual reference; require actual LW
and SW gas-optics and McICA GPU launches in `device` mode, no kernel
launches in either hidden-GPU host mode, and failure in hidden-GPU
`device` mode. Check SP and DP, saved fluxes/pressure/derivatives, and
partial ranges (the initial case is columns 5–29 with block size 7).
The manual SP path does not satisfy the original small-case strict
host/device SW gate without the separate SP fix. Do not waive that gate
or use the manual SP result as a deployment pass.

## Tiling qualification

`ECRAD_FULL_BATCH_SIZE` is a private device-only control in **logical
radiation blocks**, not columns. Unset or zero uses the logical block
width from `nblocksize`. A positive unsigned decimal value groups that
many adjacent blocks into a device tile, capped at the physical domain
width. The active range still determines the first/last column processed
and may end in a partial tile. Internal solver batching is separate.
For example `nblocksize=32` with `ECRAD_FULL_BATCH_SIZE=4` requests
128 columns per device tile. The host algorithm has no such control;
set its `nblocksize` to the actual device tile width for a matched
host/device layout.

On A100, check uniform and mixed-tropopause meridian cases (active
5–29, logical block 7) at zero, two and 99 blocks per tile (widths 7,
14 and capped 32). Check the public 16,960-column case at 32 and 128
columns, preserving logical order and controlled per-column sampling.
Require finite same-mode agreement with the manual reference at each
layout and verify trace-reported device kernels and tile widths.
Invalid tile values (`/`, `,`, negative, trailing tokens, overflow)
must fail before uploading caller-owned fields. Measure data refresh
and transfer/residency separately before production deployment.

**Accepted deviation:** On the public large fixture (16,960 columns,
active range 5–16,960, logical block 32, tile 128), the A100 SP
host/device comparison in job 38741272 reported an `lw_derivative`
difference of `5.7578086853e-5` against `1e-5`, confined to column 10256.
Keep that strict failure visible and the limit unchanged. The earlier
matched-cloud-sampling control reduced the maximum to `7.749e-7` (job
38523242). The reproduced result is accepted for this OpenACC
configuration and does not block integration. Reruns must match the
archived same-mode outputs and strict report; this is not a strict
pass or an exception for other fixtures or backends.

## Reentry checkpoint

The private driver is still one-shot in ordinary builds: device
shutdown releases donor process-lifetime coefficient mappings and is
not a reusable IFS teardown interface. With
`-DECRAD_PRIVATE_OPENACC_REENTRY_TEST=ON`, repeat setup, mapping,
radiation and teardown three times in a single OpenACC context:

```sh
ECRAD_IFS_EXECUTION=device "$build/bin/ecrad_ifs_select_dp" \
  uniform.nam uniform.nc output-a.nc \
  mixed.nam mixed.nc output-b.nc \
  uniform.nam uniform.nc output-a2.nc
```

In SP and DP, require three cleanup markers and compare all three
outputs exactly to isolated device runs made with the same executable.
Use non-unit bounds, a different tile/block shape in B, and real LW/SW
launch evidence. The probe checks the per-call roots and selected
fields; it does not assert cleanup of all coefficient tables or permit
simultaneous callers. Keep the existing manual coefficient reference
until an ownership candidate passes exact full-spectrum gas optics and
flux validation, including the LW band 13 fallback.
