# Running the CMake tests

Build the configured tree before running CTest. To include numerical
comparisons, configure with `-DENABLE_BITIDENTITY_TESTING=ON`; add
`-DENABLE_SINGLE_PRECISION=ON` to exercise both precisions.

```sh
# Fast component tests in every enabled precision
ctest --test-dir <build-dir> -L '^tier-fast$' --output-on-failure

# CPU driver execution and numerical comparisons
ctest --test-dir <build-dir> -L '^tier-cpu-validation$' --output-on-failure

# All configured tests, including any not assigned to a tier
ctest --test-dir <build-dir> --output-on-failure
```

The CPU validation tier includes execution-only cases. Reference and
driver comparisons are available only where configured and do not imply
that every field or configuration has a reference. Some comparisons have
nonzero tolerances or are marked as expected failures; consult
`test/ifs/CMakeLists.txt` and inspect results rather than treating an
all-green summary as proof that all comparisons agree.

Numerical comparison tests use CTest fixtures to select and run their
output-producing tests even when the comparison is selected by name:

```sh
ctest --test-dir <build-dir> -R '^nccmp_ecrad_ifs_blocked_dp_default_net$' \
  --output-on-failure
```

Do not disable automatic fixture setup for such a run. A failed producer
prevents the associated comparison from running. Build configuration and
available dependencies determine which tests and drivers are present;
FIELD_API and accelerator coverage are not implied by the CPU labels.

## Extending the test layers

The tier labels describe what a selection runs, not a claim that the
entire support matrix is covered. Add tests alongside the feature they
exercise and keep the unfiltered CTest run available.

- `tier-fast`: short, deterministic unit and component checks plus a small
  RRTMG/McICA and ecCKD/Tripleclouds blocked-driver comparison matrix,
  suitable for routine development without special hardware. When
  numerical comparisons are disabled, the blocked-driver runs remain but
  their comparison cases are absent.
- `tier-cpu-validation`: CPU driver and integration cases and their
  numerical comparisons. Include enabled precisions and relevant model,
  solver, driver and boundary cases as coverage grows.
- Accelerator validation and downstream/platform validation will need
  separate tiers when their tests are introduced. Such tests must make
  their required hardware and environment explicit; an accelerator test
  must verify device execution rather than silently accepting a fallback.

When adding a numerical comparison, give each producer a unique
`FIXTURES_SETUP` name and put all its fixture names in the comparison's
`FIXTURES_REQUIRED`, including any producer for a generated reference.
This makes filtered CTest selections include the producers, and a producer
failure skips its dependent comparison. Existing IFS helpers implement
this convention; use those helpers for new cases where appropriate.
Avoid shared output names between independently runnable cases. Test a new
filtered comparison with its generated outputs absent as well as in the
full suite.

Add orthogonal labels for dimensions such as backend, precision or driver
when there are tests that need those selections; do not make a tier label
stand in for a platform or scientific coverage claim. Document what a
test actually exercises, its input and tolerances, and any expected failure.
Test both partial blocks and nontrivial starting indices where relevant.
Use controlled random state for stochastic comparisons and compare matched
algorithms for per-column accelerator checks.

These are correctness tests, not performance benchmarks. Performance
measurements should use separately controlled builds and allocations,
matched inputs and configurations, warm-up and repeated runs; record
hardware, compiler, revision, timing boundaries, median and spread.
Keep performance workloads and result reporting separate from correctness
tiers, and do not infer a performance result from CTest execution times.
