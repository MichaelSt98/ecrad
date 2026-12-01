# Experimental IFS CPU/GPU runtime selection

In a CMake GPU build, `-DENABLE_CPU_RRTMG_COEXISTENCE=ON` adds a native
CPU RRTMG implementation and IFS entry points that select execution per call.
It also builds a host-executable version of the GPU algorithm. The option
defaults to off. This is an experimental integration path,
not an IAL integration or a replacement for the existing GPU interface.

Use the branch's normal GPU options (`ENABLE_GPU` and either `ENABLE_OMP`
or `ENABLE_ACC`), a suitable offload compiler, and, for controlled tests,
`ENABLE_BITIDENTITY_TESTING=ON`. The ordinary `RADIATION_SCHEME` entry and
its calling convention remain unchanged.

## Interface and ownership

`radiation_scheme_dispatch_mod` exports three relevant entries:

- `radiation_scheme_dispatch(LDEVICE, ...)`: select native CPU (`.false.`)
  or GPU implementation on device (`.true.`).
- `radiation_scheme_gpu_lacc(LACC, ...)`: select the **same GPU algorithm**
  on host (`.false.`) or device (`.true.`).
- `radiation_scheme_gpu(...)`: the legacy GPU implementation on device.

Both selectors prepend a logical to the legacy argument list:

```fortran
use radiation_setup, only: tradiation, setup_radiation_scheme
use radiation_setup_cpu, only: setup_cpu => setup_radiation_scheme
use radiation_scheme_dispatch_mod, only: radiation_scheme_dispatch, radiation_scheme_gpu_lacc
type(tradiation), target :: cpu_radiation, gpu_radiation
! Read and configure each object separately, then:
call setup_cpu(cpu_radiation, .true., file_name=cpu_config_file)
call setup_radiation_scheme(gpu_radiation, .true., file_name=gpu_config_file)
! call radiation_scheme_dispatch(.false., cpu_radiation, ...)
! call radiation_scheme_dispatch(.true.,  gpu_radiation, ...)
! call radiation_scheme_gpu_lacc(.false., gpu_radiation, ...) ! GPU algorithm, host
! call radiation_scheme_gpu_lacc(.true.,  gpu_radiation, ...) ! GPU algorithm, device
```

The remaining arguments, including optional arguments and active column
bounds, are those of `include/radiation_scheme.intfb.h`. The explicit CPU
external entry is `RADIATION_SCHEME_CPU`, with an interface in
`include/radiation_scheme_cpu.intfb.h`. Configure and initialize separate
objects with their respective setup routines; do not interchange them. The
caller owns their lifetime and the corresponding input and output arrays.

The device call has the existing accelerator entry's device-residency and
synchronization requirements: the caller must make the required data resident
and transfer results as appropriate. The GPU-algorithm host call uses host
arrays; the caller must synchronize inputs from the device before that call and
transfer host results if subsequent device work needs them. Selection itself
does not synchronize data. `LACC` is per call; no global device selector is
changed.

For host-only execution without an available GPU, initialize the same
`tradiation` type with device setup disabled:

```fortran
use radiation_setup, only: tradiation, setup_radiation_scheme
type(tradiation), target :: gpu_radiation
call setup_radiation_scheme(gpu_radiation, .true., file_name=gpu_config_file, lacc=.false.)
! call radiation_scheme_gpu_lacc(.false., gpu_radiation, ...)
```

For device execution, use ordinary GPU setup and ensure its coefficient data
and call inputs are resident. Initialize shared coefficient tables serially;
concurrent reinitialization and switching between independently initialized
coefficient sets have not been validated. Host and device execution use the
same GPU radiation flow and RRTMG sources with per-call accelerator control;
neither is the native CPU implementation.

`ifsrrtm/CMakeLists.txt` still contains an inactive `if( FALSE )` block for
the obsolete generated GPU-host RRTMG sources. It is not built, but should be
removed in a follow-up cleanup.

See the conditional `ECRAD_SWITCH_TEST` and `ECRAD_GPU_HOST_TEST` paths in
`driver/ecrad_ifs_driver_gpu.F90` for a working wide-array example, including
device mappings. Direct processing of blocked model arrays is not implemented.

## Validation scope

The host-executable GPU flow currently accepts RRTMG, McICA ACC, standard
cloud optics and no radiative-property dump; unsupported choices are rejected.
It is a validation path, not optimized for CPU performance. Native CPU McICA
and GPU McICA ACC sample clouds differently; compare the two executions of the
GPU algorithm for matched sampling. Other gas models and solvers, host-thread
concurrency, AMD and IAL integration are not established by this experiment.

The `ecrad_ifs_{dp,sp}_gpu_host_switch` tests alternate the two GPU execution
modes using controlled cloud inputs; `gpu_host_only` also runs setup and the
entire host calculation with the GPU hidden. `gpu_host_flux_comparison` compares
the 13 saved fields over columns 5–29, block size 7, with separate SP and DP
tolerances. The GPU switch test checks that a real accelerator is used. Runtime
tracing on NVHPC found no CUDA launches or transfers during host calls.

With NVHPC 24.5 OpenMP offload, the full GPU CTest suite is not clean: 69 of
216 tests failed, including IFS reference comparisons and SPARTACUS runs. The
unmodified GPU baseline failed 68 of 178 tests with the same named failures;
the additional single-precision blocked ecCKD/SPARTACUS failure was intermittent
in both builds (7/30 baseline runs and 4/30 refactored runs). These results do
not establish general GPU regression correctness. The native CPU suite passed
all 206 tests in both precisions.

For OpenACC, the full refactored suite failed 67 of 218 tests; the generated-copy
baseline failed the same 67 named tests out of 216. In the controlled case,
all 13 output variables matched that baseline exactly in both precisions for
both the host-only and device runs, over columns 5–29.

On one AMD EPYC 7742 / NVIDIA A100 node with NVHPC 24.5 OpenACC, 25 columns,
137 levels, one host thread and block size 7, three alternating comparisons of
the generated-copy baseline `54401cb` and this refactor used 20 measured calls
after one warm-up per mode. Mean times in milliseconds were:

| Precision | Mode | Baseline | Refactor |
| --- | --- | ---: | ---: |
| DP | Native CPU | 49.75 | 49.84 |
| DP | GPU algorithm on host | 113.32 | 113.55 |
| DP | GPU algorithm on device | 39.43 | 40.31 |
| SP | Native CPU | 41.52 | 41.64 |
| SP | GPU algorithm on host | 97.34 | 97.15 |
| SP | GPU algorithm on device | 32.50 | 33.75 |

The device figures are from the host/device switch test and include flux updates
to the host. For the separate native-CPU/device switch test, device means were
38.32 vs 39.93 ms (DP) and 32.21 vs 33.64 ms (SP). The measured device slowdown
is therefore about 2–4.5% in this small case; device-performance preservation is
not established. An Nsight Systems trace of two device calls per precision
showed the same number of CUDA kernel launches and nearly identical aggregate
GPU kernel time, but did not establish the cause of the wall-time difference.
Native CPU uses its own McICA implementation and setup. Input
data was resident and setup is excluded. These small-block timings are not a
throughput benchmark. For the same controlled case, maximum GPU
host/device net-flux differences were 1.28e-10 W m-2 in DP and 0.00684 W m-2
in SP. No identity or accuracy claim is made for other configurations.

Reproduce the two switch benchmarks on a GPU node after building with
`ENABLE_CPU_RRTMG_COEXISTENCE=ON` and `ENABLE_BITIDENTITY_TESTING=ON`:

```sh
export OMP_NUM_THREADS=1 ECRAD_BENCH_REPEATS=42
export OMP_TARGET_OFFLOAD=MANDATORY   # OpenMP-offload build
# Alternatively, for OpenACC: export ACC_DEVICE_TYPE=nvidia
ctest --test-dir <build-dir> -V \
  -R 'ecrad_ifs_(dp|sp)_(backend_switch|gpu_host_switch)'
```

Each test alternates modes, excludes the first run in each, and reports the
mean of the remaining calls. `backend_switch` compares native CPU with device;
`gpu_host_switch` compares the GPU algorithm on host and device. The device
measurement includes host flux updates; the host measurement does not perform
device transfers. Only one host thread and a small case were measured.

With bit-identity testing enabled, the `ecrad_ifs_{dp,sp}_backend_switch`
CTest cases alternate direct and dispatched CPU/GPU calls using independent
setup objects and an offset, partially filled range. For an independent numerical
comparison, run a native CPU IFS driver with `config_switch_cpu.nam` and the
legacy GPU IFS driver with `config_switch_gpu.nam`, using the same input as the
switching test. Then run `test/ifs/check_backend_switch.py` with the resulting
references, the test's `switch_cpu_flux.bin` and `output_switch_<prec>.nc`;
its `--help` lists the required arguments. Each backend is compared only with
its own reference. The Python environment needs NumPy and xarray.

The comparison script deliberately requires exact agreement. With NVHPC 24.5
on the tested NVIDIA OpenACC configuration, the switching test passed in both
precisions and the GPU results matched their legacy references exactly. The
CPU comparison was exact in double precision; in single precision the maximum
differences in all-sky and clear-sky shortwave net flux were 6.103515625e-5
W m-2, so the exact comparison fails. A native serial reference on the same
GPU node showed the same discrepancy; its cause has not been established.
The OpenMP-offload switching comparison was exact in both precisions for the
same case. These observations are not a general numerical equivalence claim.

## Full-input offline-driver benchmark

The separate blocked-driver benchmark uses the existing device entry, **not**
the new GPU-algorithm host selector or direct blocked-array IAL integration.
It provides performance context for the current worktree. On an A100/EPYC 7742
node with NVHPC 24.5, it processed 16,960 columns by 137 levels in SP using
64 CPU threads or two A100 GPUs. GPU builds had coexistence enabled; tiled
OpenACC used resident model fields. Timings include transfers and tiled
gather/scatter, but not setup or NetCDF I/O. Each case had five process groups,
one warm-up and two measured iterations per group; the table gives the median
of group medians. CPU and GPU sweeps ran in separate allocations.

| Workload | Logical NPROMA / execution width | Seconds |
| --- | --- | ---: |
| CPU McICA | 8 / 8 | 0.236 |
| CPU McICA ACC | 8 / 8 | 0.307 |
| CPU McICA | 32 / 32 | 0.298 |
| CPU McICA ACC | 32 / 32 | 0.418 |
| OpenACC McICA ACC | 32 / 32 | 2.092 |
| OpenACC McICA ACC, tiled | 32 / 1,024 | 0.225 |
| OpenACC McICA ACC, tiled | 32 / 8,192 | 0.172 |
| OpenACC McICA ACC | 8,480 / 8,480 | 0.164 |
| OpenMP-target McICA ACC | 32 / 32 | 2.293 |
| OpenMP-target McICA ACC, tiled | 32 / 1,024 | 0.255 |
| OpenMP-target McICA ACC, tiled | 32 / 8,192 | 0.203 |
| OpenMP-target McICA ACC | 8,480 / 8,480 | 0.187 |

For each GPU backend, saved outputs were exactly equal across the tested
untiled and tiled widths. CPU results were also exact across block sizes within
each solver. Against CPU McICA ACC, either GPU backend's maximum net-flux
differences were 0.003815 W m-2 longwave and 0.008834 W m-2 shortwave. Seven
of 2,340,480 longwave values exceeded the previously used 0.001 W m-2
threshold; none of the shortwave values exceeded 0.1 W m-2. CPU McICA versus
CPU McICA ACC differed by up to 45.044 W m-2 longwave and 3.587 W m-2
shortwave net flux: these different sampling paths are not an offload-only
comparison. No broad equivalence or scientific-accuracy conclusion follows.
