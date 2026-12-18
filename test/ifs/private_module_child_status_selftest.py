#!/usr/bin/env python3
"""Exercise real Ninja-child exit and unavailable POSIX wait statuses."""
# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
import argparse
import ctypes
import importlib.util
import os
from pathlib import Path
import platform
import signal
import sys
import tempfile


def set_no_cldwait():
    # This fixture uses the Linux/glibc x86-64 sigaction layout. The guard's
    # waitpid implementation itself does not depend on this ctypes layout.
    if sys.platform != 'linux' or platform.machine() != 'x86_64' or platform.libc_ver()[0] != 'glibc':
        raise RuntimeError('SA_NOCLDWAIT fixture requires Linux/glibc x86-64')
    class Sigset(ctypes.Structure):
        _fields_ = [('words', ctypes.c_ulong * 16)]
    class Sigaction(ctypes.Structure):
        _fields_ = [('handler', ctypes.c_void_p), ('mask', Sigset),
                    ('flags', ctypes.c_int), ('restorer', ctypes.c_void_p)]
    libc = ctypes.CDLL(None, use_errno=True)
    action, verified = Sigaction(), Sigaction()
    if libc.sigemptyset(ctypes.byref(action.mask)) != 0:
        raise OSError(ctypes.get_errno(), 'sigemptyset failed')
    action.handler = None  # SIG_DFL
    action.flags = 2       # Linux SA_NOCLDWAIT
    if libc.sigaction(signal.SIGCHLD, ctypes.byref(action), None) != 0:
        raise OSError(ctypes.get_errno(), 'sigaction set failed')
    if libc.sigaction(signal.SIGCHLD, None, ctypes.byref(verified)) != 0:
        raise OSError(ctypes.get_errno(), 'sigaction readback failed')
    if not (verified.flags & 2) or verified.handler:
        raise RuntimeError('SA_NOCLDWAIT readback did not match')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--graph-check', required=True)
    parser.add_argument('--root', required=True)
    args = parser.parse_args()
    spec = importlib.util.spec_from_file_location('graph_guard', args.graph_check)
    guard = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(guard)
    Path(args.root).mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='child-status-', dir=args.root) as tmp:
        root = Path(tmp)
        good, bad, signalled = root / 'exit0', root / 'exit7', root / 'signal'
        good.write_text('#!/bin/sh\nprintf "ok\\n"\nexit 0\n')
        bad.write_text('#!/bin/sh\nprintf "plausible graph\\n"\nexit 7\n')
        signalled.write_text('#!/bin/sh\nkill -TERM $$\n')
        for path in (good, bad, signalled):
            path.chmod(0o700)
        if guard.ninja(str(good), root, 'query', 'fixture') != 'ok\n':
            raise RuntimeError('normal zero-exit control failed')
        print('normal_exit0: accepted')
        for path, expected in ((bad, 'exit status 7'), (signalled, 'did not exit normally')):
            try:
                guard.ninja(str(path), root, 'query', 'fixture')
            except guard.GuardError as exc:
                if expected not in str(exc):
                    raise RuntimeError('wrong child failure: ' + str(exc))
                print(path.name + ': rejected ' + expected)
            else:
                raise RuntimeError(path.name + ': abnormal child accepted')

        for mode in ('sig_ign', 'sa_nocldwait'):
            read_fd, write_fd = os.pipe()
            child = os.fork()
            if child == 0:
                os.close(read_fd)
                code = 1
                message = ''
                try:
                    if mode == 'sig_ign':
                        signal.signal(signal.SIGCHLD, signal.SIG_IGN)
                    else:
                        set_no_cldwait()
                    try:
                        guard.ninja(str(bad), root, 'query', 'fixture')
                    except guard.GuardError as exc:
                        message = str(exc)
                        if 'status unavailable (ECHILD)' in message:
                            code = 0
                    else:
                        message = 'exit-7 child was accepted'
                except BaseException as exc:
                    message = repr(exc)
                try:
                    os.write(write_fd, message.encode('utf-8', 'replace'))
                finally:
                    os.close(write_fd)
                    os._exit(code)
            os.close(write_fd)
            try:
                message = os.read(read_fd, 65536).decode('utf-8', 'replace')
            finally:
                os.close(read_fd)
            try:
                waited, status = os.waitpid(child, 0)
            except ChildProcessError:
                raise RuntimeError(mode + ': fixture child status unavailable')
            if waited != child or not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0:
                raise RuntimeError(mode + ': child status check failed: ' + message)
            print(mode + ': rejected exit-7 child because status was unavailable')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError) as exc:
        print('private module child-status self-test: ' + str(exc), file=sys.stderr)
        sys.exit(1)
