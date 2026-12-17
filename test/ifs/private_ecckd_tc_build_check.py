#!/usr/bin/env python3
"""Audit selected combined-component compile commands in a clean Ninja build."""
import json
from pathlib import Path
import re
import shlex
import sys

src, build, commands_file = [Path(p).resolve() for p in sys.argv[1:4]]
entries = json.loads((build / 'compile_commands.json').read_text())
commands = commands_file.read_text()
pattern = r'/(?:perm/nams|etc/ecmwf/nfs/dh2_perm_a/nams)/ecrad-convergence-work/(?:builds|draft|pr-branches)/[^\s,;"\']+'
for path in re.findall(pattern, commands):
    resolved = Path(path).resolve()
    if not any(resolved == base or base in resolved.parents for base in (src, build)):
        raise SystemExit('foreign source/build path in commands: ' + str(resolved))

required = [
    'radiation/radiation_regions.F90', 'radiation/radiation_ecckd.F90',
    'radiation/radiation_ecckd_gas.F90',
    'accelerator/openacc/radiation/radiation_gas.F90',
    'accelerator/openacc/radiation/radiation_ecckd_mapping_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_optics_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_tables_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_sw_acc.F90',
    'accelerator/openacc/radiation/radiation_ecckd_sw_host_acc.F90',
    'accelerator/openacc/radiation/radiation_tripleclouds_lw_acc.F90',
    'test/ifs/private_tripleclouds_regions.F90', 'test/ifs/private_tripleclouds_regions_aba.F90',
    'test/ifs/private_ecckd_tables.F90', 'test/ifs/private_ecckd_optics.F90',
    'test/ifs/private_ecckd_sw_host.F90', 'test/ifs/private_ecckd_sw_refresh.F90',
    'test/ifs/private_ecckd_sw_units.F90', 'test/gas/gas_assert_units.F90',
    'test/ifs/private_tripleclouds_lw.F90',
]
for precision in ('sp', 'dp'):
    for relative in required:
        source = (src / relative).resolve()
        found = [e for e in entries if Path(e['file']).resolve() == source
                 and e.get('output', '').startswith('openacc.' + precision + '/')]
        if len(found) != 1:
            raise SystemExit(f'{precision} {relative}: expected one preprocess command, got {len(found)}')
        entry = found[0]
        if Path(entry['directory']).resolve() != build or not entry['output'].endswith('-pp.f90'):
            raise SystemExit(f'{precision} {relative}: unexpected build directory or preprocess output')
        args = shlex.split(entry['command'])
        if '-acc' not in args or '-gpu=cc80' not in args or ('-DPARKIND1_SINGLE' in args) != (precision == 'sp'):
            raise SystemExit(f'{precision} {relative}: wrong accelerator, architecture or precision flags')
        obj = build / (entry['output'][:-len('-pp.f90')] + '.o')
        if not obj.is_file():
            raise SystemExit(f'{precision} {relative}: missing object {obj}')
        for arg in args:
            if arg.startswith('-I') and len(arg) > 2 and Path(arg[2:]).is_absolute():
                include = Path(arg[2:]).resolve()
                if not any(include == base or base in include.parents for base in (src, build, Path('/usr/local'))):
                    raise SystemExit(f'{precision} {relative}: unexpected include {include}')
        print(precision, relative, '=>', obj)
print('COMBINED_COMPILE_COMMANDS_PASSED')
