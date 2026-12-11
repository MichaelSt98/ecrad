# Experimental private NVIDIA/OpenACC IFS driver

The initial delivery reference is the manual RRTMG/McICA path from donor
`66c348f3dbaf2224d834816ad5d29af565b5f2be`, projected onto upstream
`16cdc96755b0c303b7fe8b76b647ee772314e4b6`. The checked-in private sources
are the changed/added files from that projection needed by the flat
driver, without the donor's generated CPU wrappers, OpenMP offload or
standalone/blocked GPU drivers. `sources.cmake` names unchanged shared
sources explicitly. No Git donor checkout, staging script, or Loki is
required to configure this target.

The image is deliberately isolated while we qualify the port: it
compiles private Fortran objects and `.mod` files per precision, with
only `ecrad_private_acc_run_mode` exported. There is no shared Fortran
state between native and OpenACC. Review substitutions against the
manual reference before consolidating the copied sources. The dummy
profiling implementation is private to the OpenACC image; the native
FIAT, FIELD_API and OpenMP options are unaffected. This is not a public
library or installed driver.

Configure on Linux with NVHPC, CMake 3.25 or newer (Ninja was used for
validation), and compiler-compatible NetCDF Fortran:

```sh
cmake -S . -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DECRAD_ENABLE_PRIVATE_OPENACC=ON -DECRAD_PRIVATE_OPENACC_ARCH=cc80 \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_BITIDENTITY_TESTING=ON \
  -DECRAD_Fortran_FLAGS='-O3 -Mrecursive'
cmake --build "$build" --parallel 8 \
  --target ecrad_ifs_select_sp ecrad_ifs_select_dp ecrad_ifs_sp ecrad_ifs_dp
```

Set the architecture for the allocated NVIDIA device (`cc80` for A100).
The selector accepts the ordinary `<namelist> <input.nc> <output.nc>`
arguments and selects `ECRAD_IFS_EXECUTION=native` (default), `acc-host`
or `device` before setup. Use `McICA` in the native reference namelist,
and `McICA ACC` in the matched accelerator namelist. The selector
links the OpenACC runtime; GPU-hidden native/host execution is not a
test that the loader can operate without that runtime. For a build
with no GPU runtime at all, leave `ECRAD_ENABLE_PRIVATE_OPENACC=OFF`
and use the ordinary native targets.

Initial correctness gates: compare native to upstream native and each
accelerator mode to its same-mode manual reference; require actual LW
and SW gas-optics and McICA GPU launches in `device` mode, no kernel
launches in either hidden-GPU host mode, and failure in hidden-GPU
`device` mode. Check SP and DP, saved fluxes/pressure/derivatives, and
partial ranges (the initial case is columns 5–29 with block size 7).
The manual SP path does not satisfy the original small-case strict
host/device SW gate without the separate SP fix. Do not waive that gate
or use the manual SP result as a deployment pass.

The private driver is still one-shot: device shutdown releases donor
process-lifetime mappings and is not a reusable IFS teardown interface.
Do not treat the presence of the donor's full-pipeline tile control as
qualification of all layouts, residency or downstream cases.
