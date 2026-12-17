# ecCKD gas refresh and combined component evidence

Job `30332433` validated source commit
`d7d5badaf6e3ac1d26768360abf0903404ee1d5a`, on a new branch based on the
reviewed table child `00af56231e441bcb1f1c0787dad71c489cad26aa` and region
parent `7742402c`. The independently prepared hardening commit was `83be89de`;
its replay is `953b75ea`, followed by the multiplier A-B-A commit `d7d5bada`.
No table or region source was changed by the gas replay.

## Build and provenance

The combined SP/DP private-image build was made from that clean worktree in
the previously nonexistent out-of-tree directory
`/perm/nams/ecrad-convergence-work/builds/16-ecckd-gas-stack-clean-d7d5bada`.
It used NVHPC 24.5, OpenACC `cc80`, CMake 3.28.3/Ninja, installed ecbuild
3.14.2 and NetCDF Fortran 4.9.2, Release `-O3 -Mrecursive`, with FIAT,
FIELD_API, OMP and BITIDENTITY_TESTING disabled. Region, table and gas component
tests were enabled. No prior build objects or archives were reused. The build
and job checked the committed source hashes, key compile-command source/object
paths and precision flags, all newly built objects/modules/archives and test
executables, discovered dynamic libraries, compiler tools and installed
ecbuild CMake files. This is not a claim that every external compiler or driver
installation file was exhaustively hashed.

The job ran on an A100-SXM4-40GB and captured the verified manifests, build
logs, compile commands, source revision, device trace and results in
`/perm/nams/ecrad-convergence-work/results/ecckd-refresh-stack-30332433/`.
An earlier native-host-only preflight derived from the same test exercised the
real-coefficient sensitivity controls without claiming GPU validation; its
source, logs and hashes are in
`/perm/nams/ecrad-convergence-work/results/ecckd-refresh-host-preflight.OH39Wj5A/`.

## Results

The combined job passed 18 region tests, 10 table tests and 16 gas CPU-side
controls/guards, plus the real-device optical and host-orchestrated SW tests
in both precisions. It verified expected optical, SW staging and solar kernel
launch counts. The earlier present-output snapshots for both scaling modes
were reproduced bit-for-bit against the isolated `30320713` captures.

With real SW RGB 1.4 coefficients, each independently changed temperature,
water, pressure, scaling or total solar input passed A-B-A host/device checks;
the corresponding deliberately stale saved A was numerically rejected for B.
The nonzero cycle multiplier also passed A-B-A with a fixed synthetic,
normalized amplitude and rejected stale A. Restored device A was bit-identical
for each case, and inactive sentinels remained unchanged. For these refresh
comparisons, worst active-global relative errors were `3.280e-7` SP and
`2.651e-15` DP for optical depth, and `2.032e-7` SP and `1.265e-15` DP for
SSA; incoming solar was exact against host for these fixtures. The existing
gate is `100*epsilon*max(1e-12,max_abs_active_host)`, not a pointwise test.

With a nonzero cycle multiplier and no amplitude, absent incoming SW completed
the gas calculation; present incoming SW failed with the expected diagnostic.
With the synthetic amplitude mapped before use, both present and absent
nonzero-cycle cases passed. The separate missing-amplitude negative launched
gas kernels but no solar kernel. Host/no-visible-GPU guards and synthetic
nonfinite/inactive/numerical controls also passed.

## Scope and known limitations

These are component tests, not offline flux or coupled validation. Host-current,
unmapped and non-overlapping arrays, immutable exclusive coefficient ownership,
queue-1 ordering, and absence of concurrent callers remain caller preconditions;
pre-existing or partial mappings and stale host data are not runtime-detected.
The synthetic amplitude is a test fixture, not a physical solar-cycle product.
The native `assert_units` status currently depends on gas iteration order; H2O
is deliberately checked last here to make the scaling test meaningful. Other
gas orderings, LW orchestration, full numerical regression and coupled builds
remain unqualified. Earlier native-only GNU SP/DP builds are documented in
`ECCKD_GAS_COMPONENT_VALIDATION.md`; they were not rebuilt in this job.
