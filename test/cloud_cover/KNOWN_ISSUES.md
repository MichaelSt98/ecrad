# Native whole-flux block storage and overlap cover

This issue is separate from the longwave-derivative pointer fix and is not
waived by an expected-failure test. On that fix's parent, with native-order
input and the Tripleclouds LW solver, allocating the entire `flux_type` for
columns 5:11 causes `calc_overlap_matrices` to use global column 8 on its assumed-shape
`cloud_cover(:)` dummy, whose upper bound is 7. Earlier columns also map to
the wrong actual elements. The same issue is independent of whether LW
derivatives are enabled. The solver's cloud-cover call and the overlap
routine are outside the scope of the derivative change.

After a Debug build of that parent with bounds checking, reproduce the failure
from the repository root (the optional mode is deliberately not registered with CTest):

```sh
<build>/test/cloud_cover.dp/ecrad_dp_reverse_cloud_cover whole_flux_block_native
```

The exact foundation parent `87b4cbc3c010f7a59ef2315e918fb95eb0ceb1ac`
and the derivative candidate were also reproduced with the standalone
`lw-full-block-probe.F90` and `lw-full-block-enabled-probe.F90` fixtures.
Their logs are retained outside the checkout in the session's `opencode/`
temporary directory as `lw-full-block-probe.log` and
`lw-full-block-enabled-probe.log`, respectively. The parent fixture disables
derivatives; the candidate fixture enables them. Both fail with index 8 and
upper bound 7 in `radiation_overlap.F90`.

The derivative block regression instead keeps **all other flux pointers**
globally based and separately allocates only `flux%lw_derivatives(5:11,:)`.
Passing that test does not establish support for a whole block-sized flux.

`native_cover_solver_blocks` now checks native ecCKD Tripleclouds and
SPARTACUS SW/LW with global atmospheric inputs, whole 5:11 flux allocations,
and wider block-based cover pointers. It does not qualify midnight TOA,
reverse spectral outputs, DWD vector reductions, or block-sized atmospheric
arrays. The public overlap interface still expects globally indexed cover.
