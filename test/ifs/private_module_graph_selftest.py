#!/usr/bin/env python3
"""Adversarial checks using copied real compile records and the Ninja graph."""
# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
import argparse
import copy
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile


def command_with(row, replace_source=None, replace_private=None, add_include=None,
                 add_system_include=None, module=None, output=None, response=None):
    result = copy.deepcopy(row)
    args = shlex.split(result['command'])
    if replace_source is not None:
        args[args.index('-c') + 1] = replace_source
        result['file'] = replace_source
    if replace_private is not None:
        old, new = replace_private
        replaced = False
        for i, arg in enumerate(args):
            if arg == '-I' + old:
                args[i] = '-I' + new
                replaced = True
            elif arg == '-I' and i + 1 < len(args) and args[i + 1] == old:
                args[i + 1] = new
                replaced = True
        if not replaced:
            raise RuntimeError('private include not present in copied record')
    if add_include is not None:
        args[args.index('-c'):args.index('-c')] = ['-I' + add_include]
    if add_system_include is not None:
        args[args.index('-c'):args.index('-c')] = ['-isystem', add_system_include]
    if response is not None:
        args[args.index('-c'):args.index('-c')] = [response]
    if module is not None:
        args[args.index('-module') + 1] = module
    if output is not None:
        args[args.index('-o') + 1] = output
    result['command'] = ' '.join(shlex.quote(a) for a in args)
    return result


def main():
    parser = argparse.ArgumentParser()
    for opt in ('db', 'build', 'abort-target', 'abort-program', 'abort-output',
                'tile-target', 'tile-program', 'tile-output', 'tile-manifest',
                'private', 'native-dp', 'native-sp', 'ninja', 'compiler',
                'cmake', 'check', 'graph-check', 'alternate-source', 'root'):
        parser.add_argument('--' + opt, required=True)
    args = parser.parse_args()
    with open(args.db) as stream:
        records = json.load(stream)

    def rows(target):
        marker = 'CMakeFiles/' + target + '.dir/'
        return [copy.deepcopy(r) for r in records if marker in r.get('output', '')]

    abort = rows(args.abort_target)
    tile = rows(args.tile_target)
    if len(abort) != 1 or len(tile) != 4:
        raise RuntimeError('real copied record counts are not abort=1 and tile=4')
    Path(args.root).mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='module-graph-', dir=args.root) as tmp:
        scratch = Path(tmp)
        os.symlink(str(Path(args.native_dp).parent), str(scratch / 'native-parent'))
        os.symlink(str(Path(args.private).parent), str(scratch / 'private-parent'))
        os.symlink(str(Path(abort[0]['file']).parent), str(scratch / 'source-parent'))
        os.symlink(str(Path(args.abort_output).parent), str(scratch / 'output-parent'))
        native_alias = str(scratch / 'native-parent' / Path(args.native_dp).name)
        private_alias = str(scratch / 'private-parent' / Path(args.private).name)
        output_alias = str(scratch / 'output-parent' / Path(args.abort_output).name)
        proc_native = '/proc/self/root' + os.path.abspath(args.native_dp)
        proc_private = '/proc/self/root' + os.path.abspath(args.private)
        if not os.path.isdir(proc_native) or not os.path.isdir(proc_private):
            raise RuntimeError('/proc/self/root aliases unavailable; cannot run required control')

        def run_case(name, entries, expect=None, tile_case=False, private=None, first=None,
                     output=None, missing_db=False, extra_env=None):
            dbpath = scratch / (name + '.json')
            if not missing_db:
                dbpath.write_text(json.dumps(entries))
            target = args.tile_target if tile_case else args.abort_target
            program = args.tile_program if tile_case else args.abort_program
            outdir = output or (args.tile_output if tile_case else args.abort_output)
            firstdir = first or (args.tile_output if tile_case else args.private)
            cmd = [args.cmake, '-DCOMPILE_DB=' + str(dbpath), '-DTARGET_NAME=' + target,
                   '-DOUTPUT_DIR=' + outdir, '-DFIRST_INCLUDE=' + firstdir,
                   '-DPRIVATE_MODULE=' + (private or args.private), '-DNATIVE_DP=' + args.native_dp,
                   '-DNATIVE_SP=' + args.native_sp, '-DALLOW_LOCAL_MODULES=' + ('ON' if tile_case else 'OFF'),
                   '-DLOCAL_MANIFEST=' + args.tile_manifest, '-DBUILD_DIR=' + args.build,
                   '-DPROGRAM=' + program, '-DNINJA=' + args.ninja, '-DCOMPILER=' + args.compiler,
                   '-DPYTHON=' + sys.executable, '-DGRAPH_CHECK=' + args.graph_check, '-P', args.check]
            env = os.environ.copy()
            if extra_env:
                env.update(extra_env)
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  universal_newlines=True, env=env)
            text = proc.stdout + proc.stderr
            if expect is None:
                if proc.returncode:
                    raise RuntimeError(name + ': unexpected rejection\n' + text)
            elif proc.returncode == 0 or expect not in text:
                raise RuntimeError(name + ': expected ' + expect + '\n' + text)
            print(name + ': ' + ('accepted' if expect is None else 'rejected ' + expect))

        run_case('real_abort', abort)
        run_case('real_tile', tile, tile_case=True)
        run_case('missing_one_of_four', tile[:-1], 'missing compile DB target object', tile_case=True)
        run_case('duplicate_abort', abort + abort, 'duplicate compile DB target object')
        object_alias = scratch / 'object-alias.o'
        os.symlink(str(Path(args.build) / abort[0]['output']), str(object_alias))
        alias_row = command_with(abort[0], output=str(object_alias))
        alias_row['output'] = str(object_alias)
        run_case('duplicate_object_alias', abort + [alias_row], 'duplicate compile DB target object')
        missing_output = copy.deepcopy(abort[0]); del missing_output['output']
        run_case('missing_output_field', [missing_output], 'target compile DB entry missing output')
        run_case('missing_database', [], 'No such file or directory', missing_db=True)
        missing_dir = copy.deepcopy(abort[0]); missing_dir['directory'] = str(scratch / 'missing-directory')
        run_case('missing_directory', [missing_dir], 'compile DB directory missing')
        missing_source = copy.deepcopy(abort[0]); missing_source['file'] = str(scratch / 'missing-source' / 'fake.F90')
        run_case('missing_source', [missing_source], 'compile DB source file missing')
        forged = copy.deepcopy(abort[0]); forged['file'] = args.alternate_source
        run_case('forged_file', [forged], 'compile DB source differs from Ninja source')
        both = command_with(abort[0], replace_source=args.alternate_source)
        run_case('forged_file_and_command', [both], 'compile DB source differs from Ninja source')
        run_case('forged_output', [command_with(abort[0], output=tile[0]['output'])], 'compile command output differs')
        run_case('native_symlink_parent', [command_with(abort[0], add_include=native_alias)], 'native module include is present')
        run_case('native_proc_alias', [command_with(abort[0], add_include=proc_native)], 'native module include is present')
        run_case('native_isystem_alias', [command_with(abort[0], add_system_include=native_alias)], 'native module include is present')
        run_case('native_module_alias', [command_with(abort[0], module=proc_native)], 'wrong NVHPC -module')
        run_case('native_as_private_root', abort, 'private module root does not match', private=native_alias, first=native_alias)
        run_case('native_as_output_root', abort, 'test module output aliases a native', output=proc_native)
        extra = scratch / 'unexpected-include'; extra.mkdir()
        run_case('forged_include_order', [command_with(abort[0], add_include=str(extra))], 'Ninja compiler include order differs')
        run_case('response_file', [command_with(abort[0], response='@unsupported.rsp')], 'unsupported response/shell syntax')
        (extra / 'RaDiAtIoN_CoNfIg.MoD').write_text('synthetic stale module')
        run_case('environment_search_path', abort, 'environment search directory contains an imported module',
                 extra_env={'CPATH': str(extra)})
        run_case('environment_native_alias', abort, 'native module environment include is present',
                 extra_env={'CPATH': native_alias})
        run_case('environment_unknown_flags', abort, 'unsupported environment-provided search options',
                 extra_env={'NVFORTRANFLAGS': '-I' + str(extra)})
        run_case('private_symlink_parent', [command_with(abort[0], replace_private=(args.private, private_alias))],
                 private=private_alias, first=private_alias)
        run_case('private_proc_alias', [command_with(abort[0], replace_private=(args.private, proc_private))],
                 private=proc_private, first=proc_private)
        run_case('output_symlink_parent', [command_with(abort[0], module=output_alias)], output=output_alias)
        source_alias = str(scratch / 'source-parent' / Path(abort[0]['file']).name)
        run_case('source_symlink_parent', [command_with(abort[0], replace_source=source_alias)])


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, RuntimeError) as exc:
        print('private module graph self-test: ' + str(exc), file=sys.stderr)
        sys.exit(1)
