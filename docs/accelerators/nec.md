# NEC SX-Aurora / downstream qualification checkpoint

This is preparation, not a NEC support claim. Keep the CPU-only and
downstream paths independent of NVIDIA/AMD offload libraries. Do not
change the native defaults or add GNU-only fixes to the NEC path.

## Baselines and build

- Upstream: compare against the pinned `main` and the CPU/testing branch
  under the same compiler, build flags, data and physics.
- DWD: start from `dwd-master` at
  `c27b3b07f53622f7fa47553141a67c3bd664041e` and the local
  `investigation/dwd-nec` correction that registers the three ACC-named
  solver sources already required by that donor's CPU build. Do not
  cherry-pick the donor branch into upstream wholesale. Those file names
  do not mean this CPU configuration needs an accelerator runtime.

First confirm with the downstream maintainer: NEC model, compiler/version,
Fortran driver, VE runtime, compatible VE NetCDF Fortran/FIAT dependencies,
build system used in production, required precision(s), and the actual
ICON/DWD gas/solver and diagnostics combinations. Collect representative
namelists and input or an approved reproducible substitute. Use the NEC
compiler's supplied platform configuration rather than manually defining
`__SX__` in a NEC build.

Configure separate CMake build directories for upstream and DWD, e.g.
on the NEC environment with a local toolchain configuration:

```sh
cmake -S "$src" -B "$build" \
  -DCMAKE_TOOLCHAIN_FILE="$nec_toolchain" -DCMAKE_BUILD_TYPE=Release \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_DOUBLE_PRECISION=ON \
  -DENABLE_BITIDENTITY_TESTING=ON
cmake --build "$build" --parallel "$jobs"
ctest --test-dir "$build" --show-only
ctest --test-dir "$build" --output-on-failure --no-tests=error
```

Use the site-approved VE runner/launcher or `CMAKE_CROSSCOMPILING_EMULATOR`
when required; confirm that the actual ecRad test processes execute on
the VE. If using the downstream Makefile instead, retain the exact
profile, optimization flags and launch commands in the results. Check
module paths, actual compile/link flags, and whether CTest skips or
inverts failures; preserve raw logs for comparisons marked `WILL_FAIL`.
Do not treat an omitted test as a pass.

## Required runs

| Case | Check |
|---|---|
| Standalone and IFS/blocked reference suites | SP and DP when available, including finite values and branch thresholds. Exercise each producer before its comparison. |
| RRTMG/McICA | Matched inputs, random state, generator and logical block order; small with non-unit range/partial tail and large with the downstream decomposition. Compare all saved fluxes and derivatives without changing tolerances. |
| ecCKD/Tripleclouds | Required diagnostic and scattering settings. Include a large/unblocked run with changed atmospheric fields and a small case that exposes non-one-based or partial-vector errors. |
| DWD/ICON production caller | Confirm agreed precision(s) and physics; exercise repeated calls, multi-thread/vector paths, disabled diagnostics and missing species where applicable. Use the actual downstream layout before claiming support. |
| Optimized build | Capture vectorization reports for gas optics and solvers. Time equivalent input preparation, radiation and output boundaries separately; compare with the current optimized DWD baseline on the same hardware. |

Archive revision and dirty status, dependency versions, toolchain file,
compile/vectorization logs, result checks and raw timings, affinity,
and hashes of input/namelist/reference files. Record every failure or
unsupported combination separately. Keep the CPU numerical tests and
the VE performance test as distinct gates.

## Evidence before hardware access

The corrected DWD donor passed 170/170 configured CTest entries under
GNU 13.2 Debug in the ordinary and forced-`__SX__` builds, including
expected failures. Same-namelist SP/DP screens covered RRTMG/McICA and
ecCKD/Tripleclouds but did not prove matched McICA sampling. The SP
screens differed by up to 0.0823 W m⁻² for RRTMG/McICA and 0.0104 W m⁻²
for ecCKD/Tripleclouds; do not use those differences as thresholds.
GNU does not validate NEC directives, vectorization or hardware results.

- [ ] Confirm production combinations, data, precision, and access.
- [ ] Return actual NEC compiler/VE builds and SP/DP correctness reports.
- [ ] Return large/unblocked and downstream caller results.
- [ ] Return vectorization reports and matched optimized timings.
