# Experimental IFS CPU/GPU runtime selection

In a CMake GPU build, `-DENABLE_CPU_RRTMG_COEXISTENCE=ON` adds a native
CPU RRTMG implementation and an IFS entry point that selects a backend per
call. The option defaults to off. This is an experimental integration path,
not an IAL integration or a replacement for the existing GPU interface.

Use the branch's normal GPU options (`ENABLE_GPU` and either `ENABLE_OMP`
or `ENABLE_ACC`), a suitable offload compiler, and, for controlled tests,
`ENABLE_BITIDENTITY_TESTING=ON`. The ordinary `RADIATION_SCHEME` entry and
its calling convention remain unchanged.

## Interface and ownership

`radiation_scheme_dispatch_mod` exports `radiation_scheme_dispatch` and
`radiation_scheme_gpu`. The latter has the same arguments as the legacy
`RADIATION_SCHEME`; the dispatcher prepends a logical `LDEVICE` argument:

```fortran
use radiation_setup, only: tradiation, setup_radiation_scheme
use radiation_setup_cpu, only: setup_cpu => setup_radiation_scheme
use radiation_scheme_dispatch_mod, only: radiation_scheme_dispatch
type(tradiation), target :: cpu_radiation, gpu_radiation
! Read and configure each object separately, then:
call setup_cpu(cpu_radiation, .true., file_name=cpu_config_file)
call setup_radiation_scheme(gpu_radiation, .true., file_name=gpu_config_file)
! call radiation_scheme_dispatch(.false., cpu_radiation, ...)
! call radiation_scheme_dispatch(.true.,  gpu_radiation, ...)
```

The remaining arguments, including optional arguments and active column
bounds, are those of `include/radiation_scheme.intfb.h`. The explicit CPU
external entry is `RADIATION_SCHEME_CPU`, with an interface in
`include/radiation_scheme_cpu.intfb.h`. Configure and initialize separate
objects with their respective setup routines; do not interchange them. The
caller owns their lifetime and the corresponding input and output arrays.

The GPU call has the existing accelerator entry's device-residency and
synchronization requirements: the caller must make the required data resident
and transfer results as appropriate. Dispatch does not map data or make a GPU
implementation safe for host execution. A CPU call instead uses host data.
See the conditional `ECRAD_SWITCH_TEST` path in
`driver/ecrad_ifs_driver_gpu.F90` for a working wide-array example, including
device mappings. Direct processing of blocked model arrays is not implemented.

## Validation scope

The intended configuration is RRTMG with native CPU McICA and GPU McICA ACC.
CPU McICA ACC is explicitly rejected; it is not the native CPU solver. These
two McICA implementations sample clouds differently, so compare each backend
against its own controlled reference, not against one another. Other gas models
and solvers, host-thread concurrency, AMD and IAL integration are not established
by this experiment.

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
