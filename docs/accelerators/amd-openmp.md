# AMD/OpenMP qualification runbook

Prepared for when an AMD allocation is available; **not run on AMD**.
This is not a dependency of the first NVIDIA/OpenACC delivery. Run
correctness before reserving a node for performance.

## 1. Confirm the toolchain and mandatory offload

On an allocated AMD node, record the node/partition, `rocminfo` GPU agent
and architecture, ROCm and Fortran compiler versions, loaded modules,
NetCDF Fortran installation, and scheduler device binding. The historical
MI350P run used `gfx950` with AFAR 24.3.0; don't assume that combination
or reuse the old `gfx942` flags without checking. Keep the device mask
provided by the scheduler. Use a single allocated device for bring-up.

With the same compiler and architecture flags to be used for ecRad
(example for AFAR/LLVM Flang, substitute the actual executable and arch):

```sh
fc=/path/to/flang
arch=gfx950
guide=/absolute/path/to/ecrad/docs/accelerators
"$fc" -O2 -fopenmp --offload-arch="$arch" \
  "$guide/amd-openmp-preflight.F90" -o ./amd-openmp-preflight
OMP_TARGET_OFFLOAD=MANDATORY ./amd-openmp-preflight
if OMP_TARGET_OFFLOAD=DISABLED ./amd-openmp-preflight; then
    echo 'ERROR: preflight accepted host execution' >&2
    exit 1
fi
```

The positive run checks a device region and partial updates into an
existing mapping. The negative control must fail. Stop here if the
positive fails: diagnose the compiler/runtime, device access or mapping
before interpreting ecRad output. This probe does not establish that
ecRad itself uses the device.

## 2. RRTMG/McICA donor and candidate

Start with `origin/master-omp` at `528c1c2eee5aedc2614a251682ddeda5adb5e7b9`
as a donor functional baseline, not a proven optimized AMD baseline.
Use separate out-of-tree directories for donor and candidate; use the
same compiler, dependencies, and controlled input settings. On that
donor the backend flags are:

```sh
cmake -S "$donor" -B "$build" -DCMAKE_Fortran_COMPILER="$fc" \
  -DCMAKE_BUILD_TYPE=Release -DENABLE_ACC=OFF -DENABLE_OMP=ON \
  -DENABLE_GPU=ON -DENABLE_DOUBLE_PRECISION=ON -DENABLE_SINGLE_PRECISION=ON \
  -DENABLE_BITIDENTITY_TESTING=ON \
  -DCMAKE_Fortran_FLAGS="-fopenmp --offload-arch=$arch" \
  -DECRAD_Fortran_FLAGS=-O3
cmake --build "$build" --parallel 8
OMP_TARGET_OFFLOAD=MANDATORY OMP_NUM_THREADS=1 \
  ctest --test-dir "$build" --show-only -R '_(sp|dp)_(mcica_acc|noaer_acc)(_|$)'
OMP_TARGET_OFFLOAD=MANDATORY OMP_NUM_THREADS=1 \
  ctest --test-dir "$build" --output-on-failure --no-tests=error \
    -R '_(sp|dp)_(mcica_acc|noaer_acc)(_|$)'
```

Use compiler-compatible NetCDF and set `NetCDF_ROOT` if discovery
requires it. Confirm the reported OpenMP GPU backend and actual
compile/link flags. Some newer trees instead use
`-DECRAD_GPU_BACKEND=OMP`; check their build rules, don't silently drop
the offload flags. The regex selects producers and comparisons for the
donor's standalone, IFS and blocked drivers; verify the inventory before
using it on the candidate. The donor marks SP comparisons `WILL_FAIL`.
Use `ctest --show-only=json-v1` to recover each comparison's command
and working directory. After its producer runs, rerun the comparison
directly and report its raw exit code and maxima, not the inverted CTest
status as an SP science pass.

Run the following on donor and candidate in SP and DP, with
`OMP_TARGET_OFFLOAD=MANDATORY`. Use equivalent inputs, diagnostic flags,
sampling controls and logical block order when comparing results.

| Case | What to check |
|---|---|
| Stock meridian, McICA ACC and no-aerosol variant | All registered drivers and comparisons. Trace real LW/SW RRTMG and McICA GPU kernels in a separate untimed run; the standalone preflight or a successful process exit is not enough. |
| Flat IFS partial range `5:29`, block 7 | Non-unit start and short last block. Run the same case on a mixed-tropopause fixture and inspect raw band outputs, including lower/upper paths and the mixed tail. Use the case/config provenance from the NVIDIA tests, not their output as the AMD numerical oracle. |
| Blocked 65-column physical subset of the large fixture | Logical block 32, tiled 64+1; compare with the non-tiled layout and repeat with refreshed inputs. Physically subset the input: some blocked drivers ignore `iendcol`. Check the actual processed columns, not just output dimensions. |
| Public 16,960-column fixture | Logical blocks 32 and 128, tiled and unblocked where supported. Exercise partial tiles, internal batching and residency; validate the large/unblocked DWD case separately with its matched input/config. |

The [public large fixture](https://object-store.os-api.cci1.ecmwf.int/maelstrom-ap3/rad4NN_inputs_2020010100_0c0.nc)
has SHA-256 `214b418cccfaac72b2f772eb7a8135ac8e8f8a2719fed96764d6caef51d5cb89`.
Archive namelists, actual input hashes, device traces and all 13 saved fields
where enabled. Check finite values,
matching shapes, masks and pressure before flux comparisons. Require
exact same-mode agreement for changes that should preserve arithmetic
and enforce existing branch thresholds for endorsed comparisons.
For host/device McICA comparisons, use matched sampling or replay a
common cloud sample as a separate diagnostic. Do not copy the NVIDIA
large-SP LW sampling exception to AMD, use native McICA as an exact
oracle for a different algorithm, or widen limits when a case fails.
For native continuity, compare against pinned upstream `main` and verify
the separate CPU-only build has no offload runtime dependency.

## 3. Follow-on ecCKD/Tripleclouds and performance

Only after RRTMG bring-up, use the separate `mi350-ecckd-omp-port`
donor at `082636f2d1ca2c5ace7c8bbc3b29edc24a256202`. Follow
`MI350_PORT_STATUS.md` for the opt-in resident build and
`test/reproduction/tripleclouds-node/run_mi350_port.sh` for the SP/DP
component, 65-column tail and node matrix. Keep its known CTest failures
visible: the historical 86/102 result is not a clean gate.

Time only configurations with valid outputs. Use an exclusive allocation,
matched cases, interleaved candidate/control runs and explicit CPU and GPU
binding. Report small/large workloads separately and split initialization,
staging and transfers, warmed resident sweeps and pullback. Include an
end-to-end measure so host staging does not disappear from the result.
Measure device launches/transfers and scratch footprint separately from
elapsed time. Compare against an appropriate optimized AMD donor on the
same hardware and retain a matched CPU control; NVIDIA numbers are not an
AMD baseline. Do not treat runbook preparation as hardware qualification.

## Checkpoint for the person running on AMD

- [ ] Return the preflight logs and compiler/offload flags.
- [ ] Return per-driver SP/DP CTest reports and raw comparison results, plus
  trace evidence for gas optics and both bands of McICA.
- [ ] Return partial/tiled and large matched outputs, including producer logs
  and evidence that refreshed data reached the device. List unsupported paths
  separately from untested or failed cases.
- [ ] Only after correctness, return paired timing and resident transfer
  counts with the GPU baseline and CPU control identified.

Keep NVIDIA/OpenMP correctness as a sibling check. Before porting AMD
workarounds to NVHPC, resolve the existing donor-generated NVIDIA
shortwave discrepancy with raw device optics versus host-after-copy
evidence. Do not rerun the previous reduced gas-only case unchanged:
it failed before producing comparable results.
