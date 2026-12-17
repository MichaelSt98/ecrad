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
including directives. The present downward sweep deliberately changes its
output declaration from `intent(out)` to `intent(inout)` to preserve unwritten
values under Fortran semantics; arithmetic is unchanged. The frozen donor
snapshot predates this interface correction. Working precision is unchanged;
no experimental higher-precision full-driver control is included.

The caller supplies correctly shaped, contiguous, non-overlapping arrays,
valid `1 <= cloud_top <= nlev+1`, meaningful overlap matrices and physical
inputs with nonzero recurrence denominators. It owns every device mapping,
updates changed inputs, orders work on queue 1, waits before host or other
queue use and before releasing mappings, and avoids concurrent mutation. The
adding routine defines all levels in the active range (zero above cloud top);
the downward sweep writes interfaces `cloud_top+1:nlev+1` only. The caller must
initialize the `intent(inout)` sweep arrays; earlier interfaces retain those
values, including the complete empty sweep when `cloud_top=nlev+1`. Inactive
columns and sweep padding are not physical results. No bounds, ownership, lifecycle,
cross-queue or device-availability checks are implemented in these kernels.

Build with NVHPC and compatible NetCDF as in `accelerator/openacc/README.md`,
adding `-DENABLE_TESTS=ON -DECRAD_PRIVATE_OPENACC_TC_LW_TEST=ON`, and build
`ecrad_acc_tripleclouds_lw_sp` and `ecrad_acc_tripleclouds_lw_dp`. CPU-side
controls, host fixture and GPU rejection are selected by
`ctest -R '^ecrad_acc_tripleclouds_lw_(controls|host_fixture|no_device|no_visible_nvidia)_'`.
Each rejection test forces NVHPC launch tracing, requires a nonzero exit and
the expected diagnostic, rejects any CUDA kernel launch, and saves raw stdout,
stderr and status separately under `openacc.<precision>/tc-lw-no-device-host.*`
or `tc-lw-no-visible-nvidia.*`. The batch runner saves these in each precision's
results directory. The synthetic no-device checker tests both output streams,
including an injected unexpected-launch message, and is also run by the job.
The regular CTest requires a real NVIDIA GPU and verifies both named CUDA
launches and metrics. The A100 script additionally compares complete SP/DP
snapshots to SHA-256-pinned donor snapshots from
`results/tc-lw-refresh-30265571/`.

For the A100 audit, finish all builds and host controls first. Run the synthetic
tests, then pass clean committed source, the completed build, frozen donor
results, an **existing empty** isolated results directory, and the baseline
commit to the submission helper. It calculates and verifies both digests and
submits one job from that results directory; do not copy hashes manually:

```sh
python3 "$src/test/ifs/test_private_tc_lw_manifest.py"
python3 "$src/test/ifs/test_private_tc_lw_runner.py"
python3 "$src/test/ifs/test_private_tc_lw_submit.py"
python3 "$src/test/ifs/test_private_tc_lw_no_device.py"
bash "$src/test/ifs/private_tc_lw_submit.sh" "$src" "$build" "$reference" "$results" cc156905
```

The manifest checks every tracked file against its commit, rejects *all*
untracked files (including ignored files and wrapper-named logs), and hashes
every entry of the separate build tree. Its digest and the helper hash are
passed to the job, which rechecks before and after the test. Only the isolated
results directory is outside this scope; it cannot provide source or build
inputs. External compiler, runtime and NetCDF installations are not included
in the build-tree manifest. The build directory must not be used by another
job during the audit. Capture the full source listing and the baseline diff
separately when comparing against `cc156905`.

The synthetic fixture has 67 allocated columns, active 5:60, nine layers,
clear/mixed masks and cloud-top values including `nlev+1`. It compares finite
device values against a separate host recurrence at absolute `100*epsilon`,
checks inactive sentinels and upper padding, and exercises same-mapping
A–B–A changes to reflectance, upward source and incoming flux together, followed
by three live, separately perturbed input cases checked against the host
recurrence. It reports four maximum absolute errors per case. It intentionally
omits both A-to-B and B-to-A device updates and detects each live stale result;
both omitted-update controls change all three inputs together, not separately.
The host fixture cannot test stale mappings because its memory is shared.
Corruption and NaN rejection controls modify synthetic test buffers or copies
of snapshots; they do not inject faults into a live GPU kernel.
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

The A100 attempt, job 30329845, failed before launching any kernel:
the site wrapper for an earlier rejected submission left an untracked
`ecsbatch.log.None` and the clean-worktree preflight rejected it. The rejected
submission requested QoS `dg` on the incompatible `gpu` partition; no job
was created for that attempt. Its wrapper log is preserved with job 30329845's
results. That attempt produced no device result; the later corrected A100 job
is described below. The preflight now prints a diagnostic on rejection.
Job 30333411 also stopped before device identification or either precision's
test: the manually supplied helper SHA-256 had `...b4c536...` rather than the
manifest and file's `...b4a536...`. Its exit-trap check then continued to the
manifest verification despite that failed helper hash because Bash suppresses
`errexit` in a function called by `if !`. The test still failed overall; no
source/build discrepancy or physics failure was observed. The runner now
returns explicitly on hash failure, including in the exit trap; synthetic
tests ensure the helper is not executed on a bad hash and that helper failure
also propagates. The submission helper computes its hashes directly and checks
them against the manifest; its fake-sbatch tests validate the exact arguments
and reject modified and untracked source.

Corrected A100 job 30337237 ran the component at commit `40a4dd1c` with
NVHPC 24.5 in SP and DP, and completed successfully. Pre/post checks matched
all 829 source entries and 3,130 build entries in the submitted manifest;
the helper digest and synthetic manifest, runner and fake-submission controls
passed. Both precisions rejected host and hidden-NVIDIA execution, traced 10
named adding and 560 named sweep launches, and passed the partial-range,
empty-sweep, padding, isolated-input and live stale-update controls. The
three-phase snapshots were byte-identical to frozen donor job 30265571 in
both precisions, despite the deliberate sweep `intent(inout)` correction.
Across all six synthetic cases, the largest absolute host-recurrence
difference was `1.7881393432617188e-7` SP and `3.3306690738754696e-16` DP;
adding albedo/source differences were zero. Full logs, snapshots, hashes,
source listings and the build manifest are under
`results/private-tc-lw-audit-40a4dd1c/` in the convergence workspace.
The job exercised the same named-launch checks directly, not the CTest device
wrapper. This is component evidence only and does not resolve the separate
full-driver SP failures or validate full LW solver physics. The historical
30337237 rejection checks required failure and the diagnostic but did **not**
preserve the raw child streams or assert absence of CUDA launches; the new
checker strengthens future runs and does not retroactively change that evidence.
A separate NVHPC 24.5 Release/Ninja SP/DP focused build passed eight local
host/no-visible-device and host-fixture tests, plus four synthetic tests of the
rejection checker. On that non-GPU host, all four raw rejection statuses were
1 and the retained stderr contained `device execution required`, with no traced
CUDA launch. These local controls are not a fresh GPU-node validation. Raw
files are in `builds/15-ecckd-tc-lw-no-device-followon/openacc.{sp,dp}/` in
the convergence workspace; the earlier A100 output is unchanged.

The temporary parent is gas commit `cec6650d`, whose table and region parents
precede their reviewed tips. Replay this slice onto the final reviewed
table/gas child and rebuild and rerun all combined tests there; no compatibility
or acceptance of the temporary stack is implied. A final full clean build and
runtime audit, including no-device raw diagnostics and the combined parent
tests, remains required.
