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

Temporary-stack preflight: NVHPC 24.5 Release/Ninja built the SP/DP test
executables and private shared images. Four host comparator/no-device controls
passed, and the snapshot checker accepted the archived donor/POC files while
rejecting synthetic truncation, bit corruption and NaN. A GNU 14.2 Release
CPU-only SP/DP build showed no GPU runtime in `ldd`; two standalone ecCKD/TC
execution smokes passed (not numerical comparisons). Their first attempt
failed because the generated namelists were not built; after building those
targets both passed. The NVHPC configure first failed because Ninja was not
loaded; the corrected configure used Ninja 1.11.1.

The one new A100 attempt, job 30329845, failed before launching any kernel:
the site wrapper for an earlier rejected submission left an untracked
`ecsbatch.log.None` and the clean-worktree preflight rejected it. The rejected
submission requested QoS `dg` on the incompatible `gpu` partition; no job
was created for that attempt. Its wrapper log is preserved with job 30329845's
results. The component has **not** passed a fresh device test; rerun the
documented A100 gate after authorization, with a clean worktree and
`gpu_debug` for that QoS. The preflight now prints a diagnostic on rejection.

The temporary parent is gas commit `cec6650d`, whose table and region parents
precede their reviewed tips. Replay this slice onto the final reviewed
table/gas child and rebuild and rerun all combined tests there; no compatibility
or acceptance of the temporary stack is implied.
