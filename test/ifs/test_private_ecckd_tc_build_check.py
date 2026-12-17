#!/usr/bin/env python3
"""Synthetic positive and corruption controls for the combined build audit."""
import ast
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

CHECK = Path(__file__).with_name('private_ecckd_tc_build_check.py').resolve()


class BuildCheckControls(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='tc-build-audit-')
        root = Path(self.tmp.name)
        self.src, self.build = root / 'src', root / 'build'
        self.src.mkdir()
        self.build.mkdir()
        tree = ast.parse(CHECK.read_text())
        required = next(ast.literal_eval(node.value) for node in tree.body
                        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == 'required'
                                                                for t in node.targets))
        self.entries = []
        for precision in ('sp', 'dp'):
            for name in required:
                source = self.src / name
                source.parent.mkdir(parents=True, exist_ok=True)
                source.touch()
                output = 'openacc.' + precision + '/' + name + '-pp.f90'
                obj = self.build / (output[:-len('-pp.f90')] + '.o')
                obj.parent.mkdir(parents=True, exist_ok=True)
                obj.touch()
                flags = '-acc -gpu=cc80 ' + ('-DPARKIND1_SINGLE ' if precision == 'sp' else '')
                self.entries.append(dict(file=str(source), directory=str(self.build), output=output,
                                         command='nvfortran ' + flags + '-I' + str(self.src) + ' -E ' + str(source)))
        self.commands = root / 'commands.txt'
        self.commands.write_text('safe commands\n')

    def tearDown(self):
        self.tmp.cleanup()

    def invoke(self):
        (self.build / 'compile_commands.json').write_text(json.dumps(self.entries))
        return subprocess.run([sys.executable, str(CHECK), str(self.src), str(self.build), str(self.commands)],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=dict(os.environ))

    def test_valid(self):
        result = self.invoke()
        self.assertEqual(0, result.returncode, result.stderr.decode())
        self.assertIn(b'COMBINED_COMPILE_COMMANDS_PASSED', result.stdout)

    def test_wrong_precision_and_missing_flags_rejected(self):
        original = self.entries[0]['command']
        self.entries[0]['command'] = self.entries[0]['command'].replace('-DPARKIND1_SINGLE', '')
        self.assertNotEqual(0, self.invoke().returncode)
        self.entries[0]['command'] = original
        self.entries[-1]['command'] = self.entries[-1]['command'].replace('-gpu=cc80', '')
        self.assertNotEqual(0, self.invoke().returncode)

    def test_foreign_command_and_include_rejected(self):
        self.commands.write_text('/perm/nams/ecrad-convergence-work/builds/foreign/x.o\n')
        self.assertNotEqual(0, self.invoke().returncode)
        self.commands.write_text('safe\n')
        self.entries[0]['command'] += ' -I/etc/unexpected'
        self.assertNotEqual(0, self.invoke().returncode)

    def test_missing_object_rejected(self):
        output = self.entries[0]['output']
        (self.build / (output[:-len('-pp.f90')] + '.o')).unlink()
        self.assertNotEqual(0, self.invoke().returncode)


if __name__ == '__main__':
    unittest.main(verbosity=2)
