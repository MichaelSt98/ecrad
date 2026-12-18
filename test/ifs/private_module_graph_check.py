#!/usr/bin/env python3
"""Bind private test compile records to Ninja's Linux/NVHPC build graph."""
# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
import argparse
import json
import os
from pathlib import Path
import re
import selectors
import shlex
import sys


class GuardError(Exception):
    pass


def fail(message):
    raise GuardError(message)


def path_at(value, base):
    value = os.fspath(value)
    if not isinstance(value, str) or any(c in value for c in ('\x00', '\n', '\r', ';')):
        fail('unsupported path encoding')
    return Path(value) if os.path.isabs(value) else Path(base) / value


def real_file(value, base, label):
    path = path_at(value, base)
    if not path.is_file():
        fail(label + ' missing or not a file: ' + str(path))
    return path.resolve(strict=True)


def file_identity(path):
    info = path.stat()
    if not info.st_ino:
        fail('filesystem did not supply a stable file inode: ' + str(path))
    return info.st_dev, info.st_ino


def directory(value, base, label):
    path = path_at(value, base)
    if not path.is_dir():
        fail(label + ' missing or not a directory: ' + str(path))
    real = path.resolve(strict=True)
    info = real.stat()
    if not info.st_ino:
        fail('filesystem did not supply a stable directory inode: ' + str(real))
    return real, (info.st_dev, info.st_ino)


def ninja(ninja_program, build, *args):
    # subprocess may synthesize status 0 on ECHILD when SIGCHLD is ignored or
    # SA_NOCLDWAIT is set. Use waitpid directly and reject unavailable status.
    stdout_read, stdout_write = os.pipe()
    try:
        stderr_read, stderr_write = os.pipe()
    except OSError:
        os.close(stdout_read)
        os.close(stdout_write)
        raise
    try:
        child = os.fork()
    except OSError:
        for fd in (stdout_read, stdout_write, stderr_read, stderr_write):
            os.close(fd)
        raise
    if child == 0:
        try:
            os.close(stdout_read)
            os.close(stderr_read)
            os.dup2(stdout_write, 1)
            os.dup2(stderr_write, 2)
            os.close(stdout_write)
            os.close(stderr_write)
            os.execv(ninja_program, [ninja_program, '-C', str(build), '-t'] + list(args))
        except BaseException as exc:
            try:
                os.write(2, ('Ninja exec failed: ' + str(exc) + '\n').encode('utf-8', 'replace'))
            finally:
                os._exit(127)
    os.close(stdout_write)
    os.close(stderr_write)
    streams = {stdout_read: bytearray(), stderr_read: bytearray()}
    read_error = None
    try:
        with selectors.DefaultSelector() as selector:
            for fd in streams:
                selector.register(fd, selectors.EVENT_READ)
            while selector.get_map():
                for key, _ in selector.select():
                    chunk = os.read(key.fd, 65536)
                    if chunk:
                        streams[key.fd].extend(chunk)
                    else:
                        selector.unregister(key.fd)
    except OSError as exc:
        read_error = exc
    finally:
        os.close(stdout_read)
        os.close(stderr_read)
    try:
        waited, status = os.waitpid(child, 0)
    except ChildProcessError:
        fail('Ninja child status unavailable (ECHILD): ' + ' '.join(args))
    if waited != child:
        fail('Ninja child status did not match the requested process')
    if read_error is not None:
        fail('Ninja graph query output could not be read: ' + str(read_error))
    if not os.WIFEXITED(status):
        fail('Ninja child did not exit normally: ' + ' '.join(args))
    if os.WEXITSTATUS(status) != 0:
        fail('Ninja graph query failed with exit status ' + str(os.WEXITSTATUS(status)) +
             ': ' + ' '.join(args) + '\n' + streams[stderr_read].decode('utf-8'))
    return streams[stdout_read].decode('utf-8')


def query_inputs(ninja_program, build, node, rule_prefix):
    output = ninja(ninja_program, build, 'query', node)
    rules, inputs, active = [], [], False
    for line in output.splitlines():
        if line.startswith('  input: '):
            rules.append(line[len('  input: '):])
            active = True
        elif line == '  outputs:':
            active = False
        elif active and line.startswith('    '):
            value = line[4:]
            if not value.startswith('|'):
                inputs.append(value)
    if len(rules) != 1 or not rules[0].startswith(rule_prefix):
        fail('unexpected Ninja rule for ' + node + ': ' + repr(rules))
    return inputs


def flags(command, compiler, build, label):
    try:
        args = shlex.split(command)
    except ValueError as exc:
        fail(label + ' cannot be parsed: ' + str(exc))
    if not args or real_file(args[0], build, label + ' compiler') != compiler:
        fail(label + ' compiler differs from configured NVHPC compiler')
    includes, modules, sources, outputs = [], [], [], []
    i = 1
    while i < len(args):
        arg = args[i]
        if arg.startswith('@') or arg in ('&&', '||', '|', ';', '>', '<'):
            fail(label + ' contains unsupported response/shell syntax')
        if arg in ('-module', '-I', '-isystem', '-c', '-o'):
            if i + 1 >= len(args):
                fail(label + ' has incomplete ' + arg)
            value = args[i + 1]
            if arg == '-module': modules.append(value)
            elif arg in ('-I', '-isystem'): includes.append(value)
            elif arg == '-c': sources.append(value)
            else: outputs.append(value)
            i += 2
            continue
        if arg.startswith('-I') and len(arg) > 2:
            includes.append(arg[2:])
        elif arg.startswith(('-module', '-isystem', '-iquote', '-idirafter', '-isysroot', '--sysroot', '-J')):
            fail(label + ' contains unsupported module/include flag: ' + arg)
        i += 1
    if len(modules) != 1 or len(sources) != 1 or len(outputs) != 1:
        fail(label + ' requires exactly one -module, -c and -o')
    return modules[0], includes, sources[0], outputs[0]


def main():
    parser = argparse.ArgumentParser()
    for option in ('db', 'target', 'program', 'build', 'private', 'output',
                   'first', 'native-dp', 'native-sp', 'ninja', 'compiler'):
        parser.add_argument('--' + option, required=True)
    parser.add_argument('--allow-local', choices=('ON', 'OFF'), required=True)
    args = parser.parse_args()
    if sys.platform != 'linux' or not re.match(r'^ecrad_acc_[A-Za-z0-9_]+$', args.target):
        fail('guard supports Linux private ecrad_acc test targets only')
    if os.environ.get('NVFORTRANFLAGS'):
        fail('unsupported environment-provided search options: NVFORTRANFLAGS')
    build, build_id = directory(args.build, os.getcwd(), 'build directory')
    compiler = real_file(args.compiler, build, 'configured compiler')
    ninja_program = str(real_file(args.ninja, build, 'Ninja executable'))
    program = real_file(args.program, build, 'test executable')
    try:
        program_rel = str(program.relative_to(build))
    except ValueError:
        fail('test executable is outside the build tree')
    if len(program.relative_to(build).parts) != 2 or not program.parent.name.startswith('openacc.'):
        fail('unsupported private executable layout: ' + str(program))
    _, private_id = directory(args.private, build, 'private module root')
    _, expected_private_id = directory(program.parent / 'module', build, 'build-graph private module root')
    if private_id != expected_private_id:
        fail('private module root does not match the test image')
    _, output_id = directory(args.output, build, 'test module output directory')
    _, first_id = directory(args.first, build, 'first include directory')
    expected_first = output_id if args.allow_local == 'ON' else private_id
    if first_id != expected_first:
        fail('configured first include does not match the private test layout')
    if output_id == private_id:
        fail('test output aliases the private image module root')
    native_ids = set()
    for suffix, supplied in (('dp', args.native_dp), ('sp', args.native_sp)):
        expected = build / ('radiation.' + suffix) / 'module'
        supplied_path = path_at(supplied, build)
        if expected.is_dir():
            _, expected_id = directory(expected, build, 'native ' + suffix + ' module root')
            _, supplied_id = directory(supplied_path, build, 'configured native ' + suffix + ' root')
            if supplied_id != expected_id:
                fail('configured native ' + suffix + ' module root is inconsistent')
            native_ids.add(expected_id)
        elif supplied_path.is_dir() or os.path.realpath(str(supplied_path)) != os.path.realpath(str(expected)):
            fail('cannot validate absent native ' + suffix + ' module root')
    if private_id in native_ids:
        fail('private module root aliases a native module root')
    if output_id in native_ids:
        fail('test module output aliases a native module root')
    environment_dirs = []
    for variable in ('CPATH', 'C_INCLUDE_PATH', 'CPLUS_INCLUDE_PATH', 'INCLUDE'):
        value = os.environ.get(variable)
        if value is None or value == '':
            continue
        for item in value.split(os.pathsep):
            # An empty path-list entry conventionally means the working dir.
            real, identity = directory(item or '.', build, variable + ' search directory')
            if identity in native_ids:
                fail('native module environment include is present, including an alias: ' + str(real))
            environment_dirs.append(real)

    link_inputs = query_inputs(ninja_program, build, program_rel,
                               'Fortran_EXECUTABLE_LINKER__' + args.target + '_')
    marker = 'CMakeFiles/' + args.target + '.dir/'
    expected, required_modules = {}, set()
    for node in link_inputs:
        if not node.endswith('.o'):
            continue
        if marker not in node:
            fail('unsupported foreign direct object in target graph: ' + node)
        obj = real_file(node, build, 'Ninja target object')
        obj_id = file_identity(obj)
        if obj_id in expected:
            fail('duplicate target object in Ninja graph: ' + node)
        pp_inputs = query_inputs(ninja_program, build, node,
                                 'Fortran_COMPILER__' + args.target + '_scanned_')
        if len(pp_inputs) != 1 or not pp_inputs[0].endswith('-pp.f90'):
            fail('unsupported Ninja scanned-object inputs: ' + node)
        pp = real_file(pp_inputs[0], build, 'Ninja preprocessed source')
        pp_sources = query_inputs(ninja_program, build, pp_inputs[0],
                                  'Fortran_PREPROCESS_SCAN__' + args.target + '_')
        ddi_node = node + '.ddi'
        if not path_at(ddi_node, build).is_file():
            fail('missing preprocessed module dependency record: ' + ddi_node)
        ddi = real_file(ddi_node, build, 'preprocessed module dependency record')
        ddi_sources = query_inputs(ninja_program, build, ddi_node,
                                   'Fortran_PREPROCESS_SCAN__' + args.target + '_')
        if len(pp_sources) != 1 or len(ddi_sources) != 1:
            fail('ambiguous Ninja preprocessor sources: ' + node)
        graph_source = real_file(pp_sources[0], build, 'Ninja source file')
        if real_file(ddi_sources[0], build, 'Ninja dependency source') != graph_source:
            fail('Ninja preprocessed source and .ddi source differ: ' + node)
        source_parent = directory(path_at(pp_sources[0], build).parent, build, 'Ninja source directory')
        if source_parent[1] != directory(graph_source.parent, build, 'canonical source directory')[1]:
            fail('source-file symlinks across directories are unsupported: ' + node)
        with ddi.open() as stream:
            dependency = json.load(stream)
        if len(dependency.get('rules', [])) != 1:
            fail('invalid .ddi rule count: ' + str(ddi))
        primary = dependency['rules'][0].get('primary-output')
        if not primary or path_at(primary, build).resolve() != obj:
            fail('module dependency record does not match Ninja object: ' + node)
        requirements = dependency['rules'][0].get('requires')
        if not isinstance(requirements, list):
            fail('missing required-module list in ' + str(ddi))
        for requirement in requirements:
            name = requirement.get('logical-name') if isinstance(requirement, dict) else None
            if not isinstance(name, str) or not re.match(r'^[A-Za-z0-9_@.-]+\.[sS]?[mM][oO][dD]$', name):
                fail('invalid required-module name in ' + str(ddi))
            required_modules.add(name.lower())
        expected[obj_id] = (obj, node, pp, graph_source, source_parent[1])
    if not expected:
        fail('Ninja graph has no test target objects')
    # Environment-provided directories are not listed in compile_commands.
    # Their compiler search order is not assumed: reject any imported module
    # found there, rather than allowing it to shadow the private interface.
    for env_dir in environment_dirs:
        for candidate in env_dir.iterdir():
            if candidate.name.lower() in required_modules and candidate.is_file():
                fail('environment search directory contains an imported module: ' + str(candidate))

    with open(args.db) as stream:
        records = json.load(stream)
    seen = set()
    for row in records:
        output = row.get('output', '')
        command = row.get('command', '')
        marked = marker in output or marker in command
        if not output:
            if marked:
                fail('target compile DB entry missing output')
            continue
        if not marked:
            # An alias may omit the target-directory spelling while still
            # naming the very same object. Include it in duplicate checking.
            possible_dir = row.get('directory', '')
            possible = path_at(output, possible_dir)
            if not possible_dir or not possible.is_file() or file_identity(possible) not in expected:
                continue
        _, record_build_id = directory(row['directory'], build, 'compile DB directory')
        if record_build_id != build_id:
            fail('compile DB directory differs from the Ninja build directory')
        obj = real_file(output, build, 'compile DB object')
        obj_id = file_identity(obj)
        if obj_id not in expected:
            fail('compile DB object is not in the Ninja target graph: ' + output)
        if obj_id in seen:
            fail('duplicate compile DB target object: ' + output)
        seen.add(obj_id)
        graph_obj, node, pp, graph_source, source_dir_id = expected[obj_id]
        if output != node:
            fail('noncanonical compile DB object spelling: ' + output)
        if obj != graph_obj:
            fail('compile DB object path differs from Ninja object: ' + output)
        source = real_file(row['file'], build, 'compile DB source file')
        if source != graph_source:
            fail('compile DB source differs from Ninja source: ' + output)
        db_module, db_includes, db_source, db_output = flags(row['command'], compiler, build, 'compile DB command')
        if real_file(db_source, build, 'compile command source') != graph_source:
            fail('compile command source differs from Ninja source: ' + output)
        if real_file(db_output, build, 'compile command output') != obj:
            fail('compile command output differs from Ninja object: ' + output)
        actual_commands = ninja(ninja_program, build, 'commands', '-s', node).splitlines()
        if len(actual_commands) != 1:
            fail('unsupported Ninja compiler command count: ' + node)
        real_module, real_includes, real_source, real_output = flags(actual_commands[0], compiler, build, 'Ninja compiler command')
        if real_file(real_source, build, 'actual preprocessed source') != pp or real_file(real_output, build, 'actual compiler output') != obj:
            fail('Ninja compiler command differs from its object graph: ' + node)
        if directory(db_module, build, 'compile DB -module')[1] != output_id or directory(real_module, build, 'actual -module')[1] != output_id:
            fail('wrong NVHPC -module directory: ' + output)
        db_ids = [directory(x, build, 'compile DB include directory')[1] for x in db_includes]
        real_ids = [directory(x, build, 'actual compiler include directory')[1] for x in real_includes]
        if not db_ids or db_ids[0] != first_id or private_id not in db_ids:
            fail('private include order/root is invalid: ' + output)
        if any(x in native_ids for x in db_ids + real_ids):
            fail('native module include is present, including an alias: ' + output)
        if real_ids != [source_dir_id] + db_ids:
            fail('Ninja compiler include order differs from compile DB plus source directory: ' + output)
    if seen != set(expected):
        missing = [str(expected[x][0]) for x in set(expected) - seen]
        fail('missing compile DB target object(s): ' + ', '.join(sorted(missing)))
    for obj_id in sorted(seen, key=lambda x: expected[x][1]):
        print('VALIDATED_OBJECT=' + expected[obj_id][1])
    print('VALIDATED_OBJECT_COUNT=' + str(len(seen)))
    print(args.target + ': graph, compiler commands and path identities verified for ' + str(len(seen)) + ' object(s)')


if __name__ == '__main__':
    try:
        main()
    except (GuardError, OSError, ValueError, KeyError, TypeError) as exc:
        print('private module graph guard: ' + str(exc), file=sys.stderr)
        sys.exit(1)
