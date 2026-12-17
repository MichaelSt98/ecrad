#!/usr/bin/env python3
"""Validate key compile commands and object locations for the clean build."""
import json
import re
import shlex
import sys
from pathlib import Path

src = Path(sys.argv[1]).resolve()
build = Path(sys.argv[2]).resolve()
entries = json.loads((build / 'compile_commands.json').read_text())
commands = (build / 'provenance' / 'commands.txt').read_text()
pattern = r'/(?:perm/nams|etc/ecmwf/nfs/dh2_perm_a/nams)/ecrad-convergence-work/(?:builds|pr-branches)/[^\s,;"\']+'
for path in re.findall(pattern, commands):
    resolved = Path(path).resolve()
    if not any(resolved == base or base in resolved.parents for base in (src, build)):
        raise SystemExit(f'compile/link command references another worktree or build: {resolved}')
required = [
    'radiation/radiation_ecckd.F90',
    'radiation/radiation_ecckd_gas.F90',
    'accelerator/openacc/radiation/radiation_gas.F90',
    'accelerator/openacc/radiation/radiation_ecckd_mapping_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_optics_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_tables_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_sw_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_sw_host_acc.F90',
    'test/ifs/private_ecckd_optics.F90',
    'test/ifs/private_ecckd_sw_host.F90',
    'test/ifs/private_ecckd_sw_refresh.F90',
    'test/ifs/private_ecckd_sw_units.F90',
    'test/gas/gas_assert_units.F90',
    'test/ifs/private_ecckd_tables.F90',
    'test/ifs/private_tripleclouds_regions.F90',
    'test/ifs/private_tripleclouds_regions_aba.F90',
]

for precision in ('sp', 'dp'):
    for relative in required:
        source = (src / relative).resolve()
        found = [e for e in entries if Path(e['file']).resolve() == source
                 and e.get('output', '').startswith('openacc.' + precision + '/')]
        if len(found) != 1:
            raise SystemExit(f'{precision} {relative}: expected one compile command, got {len(found)}')
        entry = found[0]
        if Path(entry['directory']).resolve() != build:
            raise SystemExit(f'{precision} {relative}: wrong build directory')
        obj = (build / entry['output']).resolve()
        try:
            obj.relative_to(build / ('openacc.' + precision))
        except ValueError:
            raise SystemExit(f'{precision} {relative}: object outside private build')
        if not obj.is_file():
            raise SystemExit(f'{precision} {relative}: missing object {obj}')
        args = shlex.split(entry['command'])
        if '-acc' not in args or '-gpu=cc80' not in args:
            raise SystemExit(f'{precision} {relative}: missing OpenACC/cc80 flags')
        if ('-DPARKIND1_SINGLE' in args) != (precision == 'sp'):
            raise SystemExit(f'{precision} {relative}: wrong precision flag')
        # Reject any include path into another worktree or build. System
        # toolchain/NetCDF includes are external and separately recorded.
        for arg in args:
            if arg.startswith('-I') and len(arg) > 2:
                path = Path(arg[2:])
                if path.is_absolute():
                    resolved = path.resolve()
                    allowed = (src, build, Path('/usr/local').resolve())
                    if not any(resolved == base or base in resolved.parents for base in allowed):
                        raise SystemExit(f'{precision} {relative}: unexpected include {resolved}')
        print(precision, relative, '=>', obj)
print('CLEAN_COMPILE_COMMANDS_PASSED')
