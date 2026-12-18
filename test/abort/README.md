# Native no-FIAT abort tests

`radiation_abort()` must report an error and terminate with a nonzero process
status. In particular, the no-FIAT `__PGI` implementation now writes the
generic diagnostic and uses `STOP 1`: NVHPC 24.5 returned status zero for its
previous character `STOP`. This intentionally changes the exit status on that
error path. The message-present, FIAT and non-PGI branches are unchanged.

The subprocess tests check the direct no-argument and message aborts, and real
gas unit and scaling assertions with and without `igas` and without `istatus`.
They require both a nonzero exit and the relevant diagnostics. Separate
successful controls check valid units and mismatches with `istatus`. They use
one gas deliberately: they do not depend on, or test, the separate all-gases
status-aggregation correction. A CMake wrapper distinguishes normal exits from
signals and checks that an unexpected return cannot pass as an abort.
It captures stdout and stderr separately, then concatenates them for regex
diagnostic matching; it makes no assertion about cross-stream ordering.

## Running

These tests are part of the regular CTest suite for each enabled precision
when tests are enabled and FIAT is disabled. To build just the affected tests
with the normal project configuration, build `ecrad_dp_abort_probe` and, if
enabled, `ecrad_sp_abort_probe`, then run:

```sh
ctest --test-dir <build-dir> -R '^ecrad_(dp|sp)_abort_' --output-on-failure
```

These are CMake/CTest tests; they are not included in `make test`.

The same tests can be run as a small standalone, no-FIAT host-only CMake
project; it compiles the repository's `parkind1`, `yomlun_ecrad`, dummy
`yomhook`, `radiation_io`, `radiation_gas_constants`, `radiation_check` and
`radiation_gas` sources directly, without NetCDF or ecbuild. It always builds
both precisions:

```sh
cmake -S test/abort -B <build-dir> -DCMAKE_Fortran_COMPILER=<compiler> -DCMAKE_BUILD_TYPE=Debug
cmake --build <build-dir> --parallel
ctest --test-dir <build-dir> --output-on-failure
```

## Review validation record

The original native review was based directly on `origin/main` commit
`9b938af4313bd33ed2d9e6fed6a46331e1347a78` (fetched 2026-12-17); no gas-status
fix was included in that review. The later integrated private stack includes
the gas-status fix. On Linux x86-64, CMake 3.26.5, standalone Debug builds were
run with NVHPC `nvfortran 24.5-1`, GNU Fortran 15.2.0 and Intel ifort 2021.4.0.
Compiler modules were `nvidia/24.5`, `gcc/15.2.0`, and `intel/2021.4.0`,
respectively. Generated flags, excluding module-output paths, were
`-g -O0 -Mbounds` (NVHPC) and `-g` (GNU and Intel); SP additionally used
`-DPARKIND1_SINGLE`. `.F90` preprocessing was compiler-selected; `HAVE_FIAT`
was not defined. There were no accelerator flags.

Before the fix, the NVHPC tests failed in both precisions for direct no-arg
abort and for unit/scale mismatch, each with and without `igas`: 10 failures
of 28, all reporting exit status 0 and the expected generic diagnostic. The
other 18 tests passed. GNU and Intel each passed 28/28 before the fix. After
the fix all three compilers passed 28/28. On NVHPC, `STOP 1` also emits its
runtime's numeric stop diagnostic; the generic error text is retained.

The regular project test targets were additionally built and passed 28/28
with NVHPC 24.5 and GNU 15.2 using Debug, FIAT/OMP/FIELD_API/bit-identity
testing disabled, both precisions enabled, and compiler-matched NetCDF 4.9.2
and 4.9.3 respectively. NVHPC's project flags included `-g -O0 -Ktrap=fp
-Mbounds`; GNU's included `-fstack-arrays -g -O0
-ffpe-trap=invalid,zero,overflow -finit-real=snan -fcheck=bounds`. SP added
`PARKIND1_SINGLE`. Only the targeted tests were run; this is not numerical
regression, optimized-build, FIAT, GPU, MPI or coupled-model validation.

Independent review of `f64f05c4` reported no correctness blocker. Since this
changes observable failure exit behavior, review follow-on changes before any
push or pull request. The recorded test provenance does not hash compiler,
runtime, linker, or other toolchain libraries.
