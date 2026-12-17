# Independent ecCKD SW input-refresh hardening

This follow-on is based on `cec6650d`, not the final region/table child.
It changes tests only; the gas component and its single-owner contracts
remain unchanged. The reviewed table child is `00af56231e441bcb1f1c0787dad71c489cad26aa`,
based on region tip `7742402c`. Transplant the gas commits onto that child
in a new clean branch and rerun the combined region/table/gas tests; do not
publish the temporary c076-based branch.

`private_ecckd_sw_refresh.F90` reads the real SW RGB 1.4 coefficients. For
temperature, water mixing ratio, pressure, the H2O units/scaling metadata, and
total solar irradiance, it varies **only one** input in each A-B-A sequence.
It compares each host/device result over active columns 5:60 of 67, tests
inactive sentinels independently, and requires restored A bit-for-bit. It
rejects a deliberately stale saved device A against the independent host B
using the same active-only `100*epsilon*max(1e-12,max_abs_active_host)` gate.
This is a numerical stale-result control: it does not deliberately leave an
input mapped or claim to test a forbidden stale-mapping contract. For a solar
change the gas optics must remain bit-identical; for atmospheric changes the
incoming solar spectrum must remain bit-identical. Input-change assertions
also ensure no second field was mutated. Pressures remain positive and ordered.

The original refresh fixture listed H2O last because it predated the fix for
an aggregate `assert_units` status that could be overwritten by a later gas.
It retains that ordering and explicitly checks the water-scaling decision.
The reviewed native fix `367b2021` and its private mirror aggregate mismatches;
`private_ecckd_sw_units.F90` separately checks mixed representations with H2O
first and last. The refresh fixture itself does not test arbitrary ordering.
The separate limitations on other private no-argument abort callers remain;
see `ECCKD_GAS_UNITS_DEPENDENCY.md`.

With a nonzero cycle multiplier, the test runs the optional-absent path against
native when no amplitude table exists, then unmaps the model before allocating
a small synthetic normalized amplitude. It remaps, tests multiplier A-B-A
and rejects stale A for nonzero B, then compares positive present and absent
cases. A separate GPU negative requires present incoming
SW with missing amplitude to abort with the expected diagnostic. A CPU-only
metrics mode verifies deliberate numerical, nonfinite and inactive corruption
controls; normal and missing-cycle runs require an actual NVIDIA device.

These are component comparisons, not full physical or coupled qualification.
The model must be initially unmapped and remain exclusively owned and immutable
until teardown. Inputs and outputs must be contiguous, non-overlapping,
host-current and unmapped. Concurrent calls, other queues/devices, coefficient
reallocation while mapped, pre-existing/partial mappings, and stale host data
remain unsupported caller-contract violations; the routine does not detect or
enforce these ownership conditions.

`private_ecckd_sw_refresh_gpu.sbatch` checks a clean-build provenance manifest
and runs both precisions, the earlier gas component tests and guards, the five
independent stale controls, both cycle cases and the missing-cycle negative.
The build is configured from the isolated worktree in a new directory, without
reusing prior object files or archives. The installed ecbuild, compiler and
NetCDF/OpenACC toolchain are external dependencies and are identified and
hashed in the provenance manifest rather than claimed as newly built.
