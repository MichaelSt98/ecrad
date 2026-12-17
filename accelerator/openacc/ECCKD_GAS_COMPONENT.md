# Private ecCKD gas-optics experiment

This slice temporarily builds on table commit `c076e86f` and region commit
`41fc0259`. The later region tip `7742402c` is not its ancestor. Transplant the
slice onto the final region/table stack after those branches finish; table
hardening `d6805762` and its later transplanted child are not included here.
Rerun the combined tests on that final stack. Do not rewrite their published
history or assume the temporary dependency is final.

These modules are private component work, with no selector, solver, offline
driver, coupled API, or native-path dispatch. The ordinary native build does
not compile them or require an OpenACC runtime. Their CMake test option is
`ECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST` (off by default). For this bounded
slice the same opt-in controls compilation of the new modules into the private
archive, so a default private selector build is unchanged. There is deliberately
no independently supported component-install or production-enable option.

`radiation_ecckd_mapping_acc` is a single-owner helper, not a general lifecycle
manager: map an initially unmapped, initialized exact model object once,
after coefficient setup; keep its allocations, values and address unchanged;
and remove the children before the parent. Use queue 1 only. Callers must
complete any other users before exit and must not concurrently enter, use or
exit the model. Reallocation, updates, duplicate/pre-existing mappings,
multi-device use and concurrent calls are outside the contract. The helpers do
not discover external owners or synchronize arbitrary queues.

`gas_optics_sw_host_acc` is a separate host-orchestrated experiment, not the
native `gas_optics` entry. It accepts only SW enabled, LW disabled, and both
gas-model selectors set to ecCKD; mixed models and enabled LW abort even when
LW optional outputs are absent. It accepts optional incoming SW: when absent,
SW absorption/Rayleigh/SSA still execute but no incoming array is mapped or
referenced. It requires the caller to select an NVIDIA device and aborts
rather than executing on the host. It maps per-call inputs and outputs, waits
for queue 1, and returns host-current results. It does not own coefficients.

The caller must supply contiguous, non-overlapping arrays, current host
inputs, and inputs **and** outputs that are unmapped for the entire call.
The model must already be mapped as above and used exclusively; other calls,
queues, mutations and teardown must not overlap. These are caller obligations,
not guarantees detected by querying OpenACC's presence table: for example a
partially mapped overlapping array or stale host input cannot be inferred
safely here. Do not connect this private entry to general production dispatch
until a broader ownership and refresh design exists.

## Component tests

Configure the private NVHPC image as in `accelerator/openacc/README.md` and
add `-DENABLE_TESTS=ON -DECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST=ON`.
Build `ecrad_acc_ecckd_optics_sp`, `ecrad_acc_ecckd_optics_dp`,
`ecrad_acc_ecckd_sw_host_sp`, and `ecrad_acc_ecckd_sw_host_dp`. Run on an
allocated NVIDIA GPU:

```sh
ctest --test-dir "$build" --output-on-failure -R '^ecrad_acc_ecckd_(optics|sw_)'
```

The optical-depth test reads real repository SW and LW coefficients,
compares absorption and SW Rayleigh separately against host calculations for
both scaling modes, and checks finite fields and inactive sentinels. Both
tests use columns 5:60 of 67. The SW test exercises present/absent incoming
output and a temperature/water A-B-A refresh in the same coefficient
mapping, including immediate host results and bit-identical restored A.
Guard tests reject mixed selectors, disabled SW, enabled LW and a hidden GPU;
the metrics-control test checks deliberately corrupted data without a GPU.
Normal tests require actual device execution. Capture `NVCOMPILER_ACC_NOTIFY=1`
logs to confirm optical-depth, SW staging and incoming-solar kernel launches.
`private_ecckd_sw_snapshot.py` can also compare the saved present-output
snapshot to the corresponding isolated interface capture from `30320713`;
its `--self-test` exercises all three field comparisons with corruption.

Numerical checks use `max_abs_error / max(1e-12,max_abs_active_reference) <=
100*epsilon(jprb)`; they are global active-region checks, not pointwise
scientific tolerances. The archived audit `30319051` motivated the explicit
active-only denominator and corruption controls. These tests are not a full
flux, solver, LW-interface, concurrent-owner or coupled qualification.
