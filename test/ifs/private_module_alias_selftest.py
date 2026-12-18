#!/usr/bin/env python3
"""Exercise a single proc-fd object alias using real copied Ninja records."""
# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
import argparse
import copy
import importlib.util
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile


def quote_args(args):
    return ' '.join(shlex.quote(a) for a in args)


def ninja_path(value):
    return str(value).replace('$', '$$').replace(' ', '$ ').replace(':', '$:')


def rewrite(command, old_source, new_source, old_output, new_output, old_private, new_private):
    args = shlex.split(command)
    for i, arg in enumerate(args):
        if arg == old_source:
            args[i] = new_source
        elif arg == '-I' + str(Path(old_source).parent):
            args[i] = '-I' + str(Path(new_source).parent)
        elif arg == '-I' + old_output:
            args[i] = '-I' + new_output
        elif arg == '-I' + old_private:
            args[i] = '-I' + new_private
        elif arg == old_output:
            args[i] = new_output
    return args


def main():
    parser = argparse.ArgumentParser()
    for opt in ('db', 'build', 'tile-target', 'tile-output', 'tile-manifest',
                'private', 'ninja', 'compiler', 'cmake', 'check', 'graph-check', 'root'):
        parser.add_argument('--' + opt, required=True)
    args = parser.parse_args()
    precision = args.tile_target.rsplit('_', 1)[-1]
    if precision not in ('dp', 'sp'):
        raise RuntimeError('invalid blocked-tiles precision')
    image_dir = 'openacc.' + precision
    with open(args.db) as stream:
        rows = [copy.deepcopy(r) for r in json.load(stream)
                if 'CMakeFiles/' + args.tile_target + '.dir/' in r.get('output', '')]
    if len(rows) != 4:
        raise RuntimeError('expected four real blocked-tiles records')
    spec = importlib.util.spec_from_file_location('graph_guard', args.graph_check)
    graph_guard = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(graph_guard)
    Path(args.root).mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='module-alias-', dir=args.root) as tmp:
        build = Path(tmp) / 'build'
        output = build / image_dir / 'module_tile_test'
        private = build / image_dir / 'module'
        native_dp = build / 'radiation.dp/module'
        native_sp = build / 'radiation.sp/module'
        for directory in (output, private, native_dp, native_sp):
            directory.mkdir(parents=True)
        for path in Path(args.tile_output).glob('*.mod'):
            shutil.copy2(path, output / path.name)
        manifest = build / 'local-modules.sha256'
        shutil.copy2(args.tile_manifest, manifest)
        program = build / image_dir / args.tile_target
        program.write_text('synthetic executable')
        rules = ['rule Fortran_EXECUTABLE_LINKER__%s_Control\n  command = true\n' % args.tile_target]
        build_rules, objects, target_index, source_dirs = [], [], None, []
        for index, row in enumerate(rows):
            obj = row['output']
            pp = obj[:-2] + '-pp.f90'
            original_source = row['file']
            source = build / 'copied-sources' / str(index) / Path(original_source).name
            source.parent.mkdir(parents=True)
            shutil.copy2(original_source, source)
            source_dirs.append(source.parent)
            for name in (obj, pp, obj + '.ddi'):
                dest = build / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(Path(args.build) / name, dest)
            ddi = json.loads((build / (obj + '.ddi')).read_text())['rules'][0]
            if any(x['logical-name'].lower() == 'ifs_blocked_tiles_acc.mod' for x in ddi['requires']):
                if target_index is not None:
                    raise RuntimeError('source-specific import is not unique')
                target_index = index
            db_args = rewrite(row['command'], original_source, str(source), args.tile_output,
                              str(output), args.private, str(private))
            row['command'] = quote_args(db_args)
            row['file'] = str(source)
            row['directory'] = str(build)
            actual = graph_guard.ninja(args.ninja, Path(args.build), 'commands', '-s', obj).strip()
            # The actual compile command's implicit source -I is the original
            # source directory, while the copied graph uses the copied source.
            actual_args = rewrite(actual, original_source, str(source), args.tile_output,
                                  str(output), args.private, str(private))
            compiler_rule = 'Fortran_COMPILER__%s_scanned_Control%d' % (args.tile_target, index)
            preprocess_rule = 'Fortran_PREPROCESS_SCAN__%s_Control%d' % (args.tile_target, index)
            rules.append('rule %s\n  command = %s\n' % (compiler_rule, quote_args(actual_args).replace('$', '$$')))
            rules.append('rule %s\n  command = true\n' % preprocess_rule)
            build_rules.append('build %s: %s %s\n' % (ninja_path(obj), compiler_rule, ninja_path(pp)))
            build_rules.append('build %s %s: %s %s\n' % (ninja_path(pp), ninja_path(obj + '.ddi'),
                                                           preprocess_rule, ninja_path(source)))
            objects.append(obj)
        if target_index is None:
            raise RuntimeError('missing source-specific module import')
        link = 'build %s: Fortran_EXECUTABLE_LINKER__%s_Control %s\n' % (
            ninja_path(image_dir + '/' + args.tile_target), args.tile_target,
            ' '.join(ninja_path(x) for x in objects))
        (build / 'build.ninja').write_text(''.join(rules) + link + ''.join(build_rules))
        db = build / 'commands.json'
        source_stale = source_dirs[target_index] / 'IfS_BlOcKeD_TiLeS_Acc.MoD'

        def run_case(label, records, expected=None):
            db.write_text(json.dumps(records))
            command = [args.cmake, '-DCOMPILE_DB=' + str(db), '-DTARGET_NAME=' + args.tile_target,
                       '-DOUTPUT_DIR=' + str(output), '-DFIRST_INCLUDE=' + str(output),
                       '-DPRIVATE_MODULE=' + str(private), '-DNATIVE_DP=' + str(native_dp),
                       '-DNATIVE_SP=' + str(native_sp), '-DALLOW_LOCAL_MODULES=ON',
                       '-DLOCAL_MANIFEST=' + str(manifest), '-DBUILD_DIR=' + str(build),
                       '-DPROGRAM=' + str(program), '-DNINJA=' + args.ninja, '-DCOMPILER=' + args.compiler,
                       '-DPYTHON=' + sys.executable, '-DGRAPH_CHECK=' + args.graph_check, '-P', args.check]
            result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
            text = result.stdout + result.stderr
            if expected is None:
                if result.returncode:
                    raise RuntimeError(label + ': unexpected rejection\n' + text)
            elif result.returncode == 0 or expected not in text:
                raise RuntimeError(label + ': expected ' + expected + '\n' + text)
            print(label + ': ' + ('accepted' if expected is None else 'rejected ' + expected))

        run_case('real-copied-clean', rows)
        source_stale.write_text('synthetic source-specific stale module')
        run_case('canonical-stale-source', rows, 'stale imported module in source directory')
        with (build / rows[target_index]['output']).open('rb') as obj:
            alias = '/proc/%d/fd/%d' % (os.getpid(), obj.fileno())
            if not Path(alias).is_file():
                raise RuntimeError('proc-fd object alias unavailable')
            altered = copy.deepcopy(rows)
            altered[target_index]['output'] = alias
            command = shlex.split(altered[target_index]['command'])
            command[command.index('-o') + 1] = alias
            altered[target_index]['command'] = quote_args(command)
            run_case('single-proc-fd-alias-with-stale-source', altered,
                     'noncanonical compile DB object spelling')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, RuntimeError) as exc:
        print('private module alias self-test: ' + str(exc), file=sys.stderr)
        sys.exit(1)
