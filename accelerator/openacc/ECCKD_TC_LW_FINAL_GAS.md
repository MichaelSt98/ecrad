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
system file are not exhaustively captured. Do not modify source, build or
provenance until the job finishes; integrity is checked before and after it.

## Combined tests

The same runner supports `host` and `device` modes, writes all outputs outside
the hashed build, and requires the exact reviewed gas parent for device mode.
It covers the parent region, table, gas refresh, mixed-gas-unit and abort
controls, plus LW recurrence, partial-range/empty-sweep sentinels, live
stale-update controls, named CUDA launches and frozen donor snapshots. The
LW host and hidden-device rejection tests save raw stdout, stderr and status,
enable tracing, and reject any CUDA kernel launch. Corruption/NaN injections
are synthetic; they do not alter a live kernel. The LW omitted-update controls
change three inputs together, while separate live tests vary them one at a time.

After all host preflights and capacity/duplicate checks, the helper
`private_ecckd_tc_submit.sh` accepts source, build, prepared provenance, an
existing empty isolated results directory, the frozen gas capture directory
from 30320713, and the frozen LW donor directory from 30265571. It validates
the manifests and references and submits exactly one A100 job from that
results directory, calculating all passed digests itself. No coupled runs,
full LW scattering, performance or scientific gate acceptance are implied.
