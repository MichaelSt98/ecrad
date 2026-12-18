# Private-image host abort checks

The no-FIAT `__PGI` no-argument branch preserves the generic error message but
now exits with status 1 instead of the zero status observed with NVHPC 24.5's
character `STOP`. Its existing `nulout` flush remains in place. FIAT and the
other compiler branches are unchanged.

With `ECRAD_ENABLE_PRIVATE_OPENACC=ON` and tests enabled, CTest registers
`ecrad_acc_abort_{noarg,message,flux}_<precision>` and
`ecrad_acc_abort_checker_selftest_<precision>`. The first two call the private
`radiation_abort` directly; `flux` exercises the private flux allocator's
missing-LW-spectral-size error, a real non-gas no-argument caller. The wrapper
requires a normal nonzero exit and the expected diagnostic. For flux it also
requires the generic abort diagnostic. It captures stdout and stderr separately
and does not assert their relative order.

The checker self-test requires rejection of a zero exit, wrong diagnostic,
SIGSEGV and a synthetic kernel-launch notification, and acceptance of a
matching normal nonzero exit. These deliberately synthetic cases test the
checker, not `radiation_abort` itself. On the
Linux-only private backend, tests hide visible NVIDIA devices, set
`ACC_DEVICE_TYPE=host`, enable NVHPC launch notifications and reject a kernel
launch notification. They do not establish device execution or performance.

The probes link the same private radiation static archive and utility/auxiliary
objects used by the private image. The image's version script hides its Fortran
symbols, so these tests do not call the hidden utility through the exported
shared library. The shared image must also be built to validate its link.
The private fix alone does not change the separate native no-FIAT utility;
this integrated review stack also contains the native fix described below.
These tests are CMake/CTest-only, not part of `make test`.

The private-stack parent `8cedad94` predates the published native fix
`35580051`; without that separate dependency, its no-OpenACC NVHPC gas-abort
tests still expose the native exit-zero bug. The integrated review stack
includes the native fix in addition to this private fix.

## Private test module isolation

NVHPC searches its `-module` output directory ahead of `-I` directories. If a
private test inherits the native precision-specific output directory, it can
compile against native interfaces even when the private include comes first.
Each private test therefore has a separate module output directory. Image
tests explicitly include and depend on the matching private radiation target;
the blocked-tiles test instead builds its own isolated helper modules.

The host-only `*_module_search_guard` tests check NVHPC's generated commands
and include order. An independent Ninja link graph supplies the exact target
object set; missing or duplicate compile-database records fail. The guard
binds existing source, object, preprocessor and `.ddi` records to the graph
and actual Ninja compiler command. Noncanonical compile-database object
spellings are rejected, and the import scanner consumes exactly the validated
object set with matching counts. Ninja child status is obtained with POSIX
`waitpid`; unavailable status, signals and nonzero exits fail. Include and
module directories are checked by realpath and Linux device/inode identity,
including aliases. It reads each
Ninja `.ddi` generated from preprocessed source and checks every required
module name, case-insensitively, against the source and test-output directories.
Missing or inconsistent records fail the guard. For a test with local modules,
only providers recorded for that target at their exact generated output paths
are exempted. Their hashes are recorded after the test executable links and
checked by later guard runs, including incremental builds.
`ecrad_acc_module_search_selftest_*` checks mixed-case `radiation_config`,
`radiation_flux`, `radiation_thermodynamics`, native search order, missing
records and both allowed and rejected local-module cases, including replacement
of a recorded local module. When the tile test is enabled,
`ecrad_acc_module_graph_selftest_*` also tests missing/duplicate real copied
records, forged paths and native/private directory aliases.
`ecrad_acc_module_alias_selftest_*` copies real blocked-tiles sources and
records to check a single proc-fd object alias alongside a source-specific
stale module. `ecrad_acc_module_child_status_selftest_*` checks a real exit 7,
signal termination, ignored SIGCHLD and SA_NOCLDWAIT. The shared gas test
also checks a private-only type component at compile time. The
`ecrad_acc_gas_link_guard_*` tests inspect the link map and executable symbol
table to verify that the private gas and gas-constants objects were selected.
These are test-only build changes; they do not alter installed modules or the
private DSO's public interface.

These guards require Linux, single-config Ninja with `-t commands -s`, NVHPC,
and a Python 3.6+ standard-library interpreter. Compiler launchers, response
files, unsupported include/module flag forms and source-file symlinks across
directories fail closed. Environment include directories must exist, must not
alias a native module directory, and must not contain imported modules;
`NVFORTRANFLAGS` is unsupported. Paths containing semicolons or newlines and
filesystems without stable inode identities are unsupported. The checks trust
the Ninja graph, compiler executable and `.ddi` records, and inspect environment
paths at guard time; they do not attest compiler built-in/startup search paths,
arbitrary environment options, concurrent tampering or local-module contents
before the post-link snapshot. Use a clean build with the same environment for
configure, build and test. This is not a security guarantee for arbitrary build
trees, arbitrary process tampering or unrelated, unimported stale files. The
Ninja status check supervises its direct child; a deadline and output bound for
a hung child or inherited pipe have not been established. The
SA_NOCLDWAIT test fixture additionally requires Linux/glibc x86-64; unsupported
platforms fail that fixture rather than silently skipping it.

Example, using a compiler-compatible NetCDF and NVHPC 24.5:

```sh
cmake -G Ninja -S . -B <build> -DCMAKE_BUILD_TYPE=Debug \
  -DENABLE_FIAT=OFF -DENABLE_SINGLE_PRECISION=ON -DENABLE_TESTS=ON \
  -DECRAD_ENABLE_PRIVATE_OPENACC=ON -DECRAD_PRIVATE_OPENACC_ARCH=cc80
cmake --build <build> --target ecrad_acc_abort_probe_dp ecrad_acc_abort_probe_sp \
  ecrad_private_acc.dp ecrad_private_acc.sp --parallel
ctest --test-dir <build> -R '^ecrad_acc_abort_' --output-on-failure
```
