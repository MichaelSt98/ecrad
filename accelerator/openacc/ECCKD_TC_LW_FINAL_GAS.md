# Combined private ecCKD/Tripleclouds LW component audit

This isolated stack replays the reviewed LW component slice onto gas commit
`bccecc7e2a30509bebdc8fff87c4f36c7fcc3e70`, whose reviewed table parent is
`00af56231e441bcb1f1c0787dad71c489cad26aa`. It changes no region, table or
gas source or tests, does not alter production dispatch, and is not a full LW
solver or offline radiation implementation. Earlier A100 LW component job
30337237 and gas-parent job 30347458 are historical, not evidence for this
new combined build. The separate SP full-driver failures remain unresolved.

## Clean build and provenance

Load NVHPC 24.5, compatible NetCDF, ecbuild 3.14.2, CMake 3.28.3, Ninja
1.11.1 and Python. With clean committed source, an **absent** build directory
and an existing empty build-record directory outside source/build, run:

```sh
bash "$src/test/ifs/private_ecckd_tc_clean_build.sh" "$src" "$build" "$records"
bash "$src/test/ifs/private_ecckd_tc_prepare.sh" "$src" "$build" "$provenance" \
  bccecc7e2a30509bebdc8fff87c4f36c7fcc3e70 "$records"
```

`$provenance` must also be an existing empty isolated directory. The clean
build captures all committed source files before and after the build and
requires equality; it builds SP/DP private region, table, gas, gas-status and
LW component tests and shared images, and captures Ninja compile commands.
Provenance verifies those snapshots against the committed tree, validates
selected component compile paths/flags and both precision objects, hashes
every source and build-tree entry, and records configure/build logs, linked
libraries, selected compiler/tool executables, NetCDF includes and ecbuild
files. External compiler installations, dynamically loaded drivers and every
system file are not exhaustively captured. The current compile-path check
does not cover every workspace directory or `-isystem` path: audit all
workspace and `-isystem` paths independently. Do not modify source, build
or provenance until the job finishes; integrity is checked before and after it.

## Combined tests

The same runner supports `host` and `device` modes and writes all outputs
outside the hashed build. Its device-mode parent check requires the reviewed
gas commit as an ancestor, not an unchanged parent slice; independently review
the parent-to-HEAD diff before relying on a new run.
It covers the parent region, table, gas refresh, mixed-gas-unit and abort
controls, plus LW recurrence, partial-range/empty-sweep sentinels, live
stale-update controls, named CUDA launches and frozen donor snapshots. The
LW host and hidden-device rejection tests save raw stdout, stderr and status,
enable tracing, and reject any CUDA kernel launch. The combined runner does
not repeat the earlier region forced-host/no-launch controls, and gas selector
guards do not assert absence of launches. Corruption/NaN injections are
synthetic; they do not alter a live kernel. The LW omitted-update controls
change three inputs together, while separate live tests vary them one at a time.

After all host preflights and capacity/duplicate checks, the helper
`private_ecckd_tc_submit.sh` accepts source, build, prepared provenance, an
existing empty isolated results directory, the frozen gas capture directory
from 30320713, and the frozen LW donor directory from 30265571. It validates
the manifests and references and submits exactly one A100 job from that
results directory, calculating all passed digests itself. Independently pin
the gas-reference capture digests: the current external manifest does not
pin the supplied reference directory's own hash file. No coupled runs, full
LW scattering, performance or scientific gate acceptance are implied.

## Combined-stack evidence

At source commit `fbbe83e24ee344a070f027a54ff6e374fae29f06`, the clean
NVHPC 24.5 Release/Ninja `cc80` SP/DP build captured identical committed-source
snapshots before and after compilation. The combined provenance checks covered
853 tracked source files and 3,153 build entries, with 19 selected source and
object compile checks per precision; 302 external tool/library and provenance
files were hashed. External compiler installations and dynamically loaded GPU
drivers remain outside exhaustive coverage. The private CMake test registrations
retain all 34 parent tests in each precision, adding five LW tests each.

A separate GNU 14.2 Release CPU-only build left the private OpenACC option at
its default OFF. SP/DP standalone executables and gas-status tests showed no
GPU runtime in `ldd`; 12 gas status/abort and ecCKD/Tripleclouds execution
tests passed. Bit-identity testing was disabled, so these are execution and
guard checks, not numerical reference comparisons. The private NVHPC build
also passed 46 SP/DP host-side tests and synthetic provenance, submission,
snapshot and no-launch controls before submission.

A100-SXM4-40GB job `30351300` completed the direct component matrix in SP/DP,
including the region, table, gas, mixed-unit and gas-status/abort parent
controls, plus LW controls. It used the corresponding parent test programs and
wrappers directly rather than running their CTest registrations. Pre/post
source/build and selected external manifest checks passed; the job captured
the raw LW forced-host and hidden-NVIDIA streams and normal nonzero statuses,
with no CUDA launch in those streams. Both LW named kernels were observed
(10 adding and 560 sweep launches per precision). The three-phase LW snapshots
matched frozen donor job 30265571 byte-for-byte, and both gas present-output
scales matched the frozen 30320713 captures in each precision.

Across six synthetic LW cases, maximum absolute error against the separate
host recurrence was `1.7881393432617188e-7` SP and
`3.3306690738754696e-16` DP; adding albedo/source errors were zero. Across
the gas refresh cases, maximum active-global relative optical-depth errors
were `3.2798567e-7` SP and `2.6501661e-15` DP, and SSA errors were
`2.0319723e-7` SP and `1.2647666e-15` DP; the tested solar values were exact.
These are component-specific comparisons, not full-solver tolerances.

Logs, raw rejection streams, snapshots, manifests and build records are under
`results/18-ecckd-tc-lw-final-gas-a100/`,
`results/18-ecckd-tc-lw-final-gas-provenance/` and
`results/18-ecckd-tc-lw-final-gas-build-records/` in the convergence workspace.
This evidence does not establish cloudy/scattering full-LW solver agreement,
whole-driver scientific acceptance, performance, or coupled lifecycle
correctness; the existing SP whole-driver discrepancies remain separate.
