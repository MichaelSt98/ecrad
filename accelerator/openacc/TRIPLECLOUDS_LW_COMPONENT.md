# Private Tripleclouds longwave recurrence

This is a reviewable component only: bottom-up adding and a single-column
downward sweep, not the native full solver, layer optics, clear-sky transport,
flux packing, derivatives, offline driver or selector. There is no dispatch
change. The native CPU-only configuration neither builds these sources nor
links a GPU runtime. `ECRAD_PRIVATE_OPENACC_TC_LW_TEST` is off by default; it
adds the component to the private radiation **static archive** and builds its
tests. No shared-image entry references it, so normal linking may omit it.

Source provenance: native longwave solver by Robin Hogan, OpenACC work by
Michael Staneker, donor `1bd375f989d292ad35f36ef691281a63e2b605af`
(`86b3aadf`, `498103b4`, `b66a936e` among the relevant donor commits).
The two recurrence routines are from the separate `poc/ecckd-tc-lw` intake,
whose comparison to the donor was whitespace/comment normalized and identical
including directives. They use working precision throughout; no experimental
higher-precision full-driver control is included.

The caller supplies correctly shaped, contiguous, non-overlapping arrays,
valid `1 <= cloud_top <= nlev+1`, meaningful overlap matrices and physical
inputs with nonzero recurrence denominators. It owns every device mapping,
updates changed inputs, orders work on queue 1, waits before host or other
queue use and before releasing mappings, and avoids concurrent mutation. The
adding routine defines all levels in the active range (zero above cloud top);
the downward sweep defines interfaces `cloud_top+1:nlev+1` only. Inactive
columns and sweep padding are not results. No bounds, ownership, lifecycle,
cross-queue or device-availability checks are implemented in these kernels.

Build with NVHPC and compatible NetCDF as in `accelerator/openacc/README.md`,
adding `-DENABLE_TESTS=ON -DECRAD_PRIVATE_OPENACC_TC_LW_TEST=ON`, and build
`ecrad_acc_tripleclouds_lw_sp` and `ecrad_acc_tripleclouds_lw_dp`. CPU-side
controls and host-execution rejection are selected by
`ctest -R '^ecrad_acc_tripleclouds_lw_(controls|no_device)_'`; normal device
tests require a real GPU. The site A100 script additionally requires named
CUDA launches and compares the complete SP/DP snapshots to SHA-256-pinned
donor snapshots from `results/tc-lw-refresh-30265571/`. Pass the build,
reference and output parent directories as its three arguments.

The synthetic fixture has 67 allocated columns, active 5:60, nine layers,
clear/mixed masks and cloud-top values including `nlev+1`. It compares finite
device values against a separate host recurrence at absolute `100*epsilon`,
checks inactive sentinels and upper padding, and exercises same-mapping
A–B–A changes to reflectance, upward source and incoming flux. It requires
every output to change in B and restore exactly, and intentionally omits the
A-to-B device update to verify stale B detection, with a stale A comparison
as well. The comparator and snapshot checker reject corruption and NaNs.
Some synthetic masks are deliberately not physically consistent.

The host recurrence is not a native solver call: the native adding and sweep
intermediates are local to the complete solver. Prior A100 job 30265571 passed
exact donor/POC snapshots for this fixture, but that is not validation of the
new build, a full solver, scattering, realistic profiles or a scientific
threshold. The separate known SP full-driver LW and SW strict failures remain
open; component agreement does not resolve or waive them.

The temporary parent is gas commit `cec6650d`, whose table and region parents
precede their reviewed tips. Replay this slice onto the final reviewed
table/gas child and rebuild and rerun all combined tests there; no compatibility
or acceptance of the temporary stack is implied.
