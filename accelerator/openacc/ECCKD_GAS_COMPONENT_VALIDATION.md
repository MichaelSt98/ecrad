# Isolated ecCKD gas component validation

This is evidence for component commit `77ee9309347b6f10714e130ddebaec987719f604`,
based on temporary table parent `c076e86f`, not the eventual reviewed stack.
It does not qualify the later table hardening or the combined region/table/gas
branch. See `ECCKD_GAS_COMPONENT.md` for the required caller restrictions.

## A100 component run

Job `30326063` completed successfully on an NVIDIA A100-SXM4-40GB with NVHPC
24.5, OpenACC `cc80`, CMake 3.28.3/Ninja, Release `-O3 -Mrecursive`, and
NetCDF Fortran 4.9.2. The private image was enabled with SP, DP and component
tests; FIAT, FIELD_API, OMP and BITIDENTITY_TESTING were disabled. The job
verified source, executable, coefficient and saved-capture hashes, actual
kernel launch counts, and the 14 CPU-side controls/guards in both precisions.
Logs and captures are under
`/perm/nams/ecrad-convergence-work/results/private-ecckd-optics-30326063/`.

The direct test used repository ecCKD 1.4 SW RGB and 1.0 LW FSCK coefficient
files, two gas-scaling modes, nine layers, and columns 5:60 of 67. Absorption
and SW Rayleigh passed finite/active/sentinel and corruption checks. Worst
active-normalized absorption errors, using the test's global active reference
norm and 1e-12 floor, were `5.422e-7` SP and `1.039e-14` DP. Maximum absolute
errors were `4.197e-5` and `8.456e-13` respectively. SW Rayleigh was exact
against host values for these inputs. The thresholds were `100*epsilon`,
approximately `1.193e-5` SP and `2.221e-14` DP; they are not pointwise gates.

The SW host entry passed present/absent incoming-SW checks, two scaling modes,
and host temperature/water A-B-A refresh while retaining the same coefficient
mapping. Both precisions restored A bit-for-bit, and present and absent calls
produced bit-identical optical depth and SSA. The initial present outputs for
both scaling modes were bit-identical to the independently captured isolated
interface results from `30320713`. Synthetic active, NaN and inactive-sentinel
controls, and a separately exercised exact-snapshot checker, passed. The log
contains 12 optical-depth and 12 SW staging launches, but only six solar-table
launches per precision, matching the six present and six absent calls.

## Native-only build and boundaries

A separate GNU Fortran 14.2/NetCDF 4.9.3 Release build with private OpenACC
disabled compiled ordinary SP and DP drivers and passed `ecrad_sp_cpu_gas_optics`
and `ecrad_dp_cpu_gas_optics` with GPUs hidden. `ldd` showed no CUDA or
OpenACC runtime dependency for either native driver. A separate private-image
configuration with the new option off did not include the new component
sources in its build graph; no selector or production dispatcher was changed.

No full regression or numerical-reference suite was run in this component
configuration. LW host orchestration, simultaneous callers, pre-existing or
partially overlapping array mappings, coefficient refresh/reallocation,
other coefficient files, coupled APIs, and full radiation fluxes remain
unqualified. Host-current/unmapped inputs and outputs, immutable exclusive
coefficient ownership and queue ordering are documented preconditions, not
runtime-enforced guarantees. Final integration requires transplanting onto the
reviewed region/table child and rerunning combined tests.
