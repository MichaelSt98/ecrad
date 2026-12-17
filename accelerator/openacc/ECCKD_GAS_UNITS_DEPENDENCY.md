# Gas-units dependency for the private ecCKD review stack

This stack starts at the tested gas component `4e26712d` and cherry-picks the
reviewed native all-gas optional-status fix `367b2021ac8c34ee4892ebf7b0f9ada1613c5660`
with `-x` provenance. The published fix is based on upstream `9b938af4` and
has not yet been assumed to be part of the future base for this stack. Once
that native fix is present upstream, prepare a new branch based on the accepted
upstream commit and replay the private gas changes without duplicating the
native fix; do not rewrite published history. Requalify the resulting stack.

The OpenACC image currently has its own `radiation_gas` module. Its aggregate
status logic mirrors the reviewed native fix. Two additional private-only
no-status mismatch calls use the message-bearing `radiation_abort` path while
preserving their existing gas-specific diagnostics. This corrects pre-existing
NVHPC behavior where the private no-message character STOP exited with status
zero. It does not change global `radiation_io` behavior and is not evidence of
a no-status defect in the SW host component, which requests an explicit status.
The same generic no-message abort behavior was independently observed in the
native utility with NVHPC/no-FIAT. Its separate upstream fix is not part of
this stack. Other private callers of no-argument `radiation_abort` are also
**not fixed or qualified** by this two-call gas-only adaptation.

The gas assertion contract test runs in SP/DP against both native and private
modules: status/no-status, units/scale, all-gas/individual-gas and permutations.
Abort controls require both a normal nonzero exit and the corresponding unit or
scale diagnostic; a crash or unrelated failure does not count. The private
test runs with the host selected and the GPU hidden.

The private SW component test uses real SW RGB 1.4 coefficients. Normalized
volume input is compared to physically equivalent H2O in ppmv, and to mixed
H2O ppmv, CO2 g/kg mass mixing ratio and O2 percent representations. It tests
H2O first, last and first again, and normalized/mixed/normalized A-B-A while
keeping one model mapping. It verifies aggregate status and concentration
conversion, host/device agreement, exact order and present/absent output
controls, finite active values, inactive sentinels, and deliberately different
water and corrupted-value negatives. Cross-representation comparisons use the
existing `100*epsilon*max(1e-12,max_abs_active_reference)` global active-only
criterion; they are not claimed bit-identical when floating-point evaluation
order differs. The normal GPU test requires an actual NVIDIA device, and a
separate hidden-device control rejects host fallback.

The experiment is still SW-only and is not wired to production dispatch or a
coupled API. Inputs/outputs must be host-current, contiguous, non-overlapping
and unmapped; coefficients must remain immutable and exclusively owned on
queue 1. Pre-existing or partial mappings, stale host values, multiple devices,
concurrent callers and general production lifecycle are not detected or
qualified. Full solver/flux and coupled execution remain outside this slice.
