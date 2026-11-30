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
`tradiation` type using `radiation_setup_gpu_host`, rather than the ordinary
GPU setup, which also initializes device coefficient data:

```fortran
use radiation_setup, only: tradiation
use radiation_setup_gpu_host, only: setup_radiation_scheme
type(tradiation), target :: gpu_radiation
call setup_radiation_scheme(gpu_radiation, .true., file_name=gpu_config_file)
! call radiation_scheme_gpu_lacc(.false., gpu_radiation, ...)
```

For device execution, use ordinary GPU setup and ensure its coefficient data
and call inputs are resident. Initialize shared coefficient tables serially;
concurrent reinitialization and switching between independently initialized
coefficient sets have not been validated. Host and device implementations are
generated from the same GPU sources with the same backend preprocessor choices;
the generated host sources have device directives disabled. They are not the
native CPU implementation. This avoids changing device kernel execution for
the host-validation path.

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

On one AMD EPYC 7742 / NVIDIA A100 node with NVHPC 24.5, 25 columns and 137
levels, one host thread, block size 7 and 10 measured calls after one warm-up
per mode, OpenACC mean wall times were 49.9 ms native CPU, 113.3 ms GPU
algorithm on host and 39.9 ms GPU on device (DP); the corresponding SP times
were 41.6 ms, 96.9 ms and 32.5 ms. Native CPU uses its own McICA implementation
and setup. GPU timings include updating fluxes to the host;
input data was resident and setup is excluded. These small-block timings are
not a throughput benchmark. For the same controlled case, maximum GPU
host/device net-flux differences were 1.28e-10 W m-2 in DP and 0.00684 W m-2
in SP. No identity or accuracy claim is made for other configurations.

Reproduce the two switch benchmarks on a GPU node after building with
`ENABLE_CPU_RRTMG_COEXISTENCE=ON` and `ENABLE_BITIDENTITY_TESTING=ON`:

```sh
export OMP_NUM_THREADS=1 ECRAD_BENCH_REPEATS=22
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
