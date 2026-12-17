#!/usr/bin/env python3
"""Synthetic controls; never modify the ecRad source or its build."""
import importlib.util
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("manifest", Path(__file__).with_name("private_tc_lw_manifest.py"))
manifest = importlib.util.module_from_spec(spec)
spec.loader.exec_module(manifest)


class Controls(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="tc-lw-manifest-")
        self.root = Path(self.tmp.name)
        self.src, self.build, self.results = [self.root / p for p in ("src", "build", "results")]
        for path in (self.src, self.build, self.results):
            path.mkdir()
        subprocess.check_call(["git", "init", "-q", str(self.src)])
        (self.src / "source.F90").write_text("original source\n")
        (self.src / ".gitignore").write_text("*.ignored\n")
        subprocess.check_call(["git", "-C", str(self.src), "add", "."])
        env = dict(os.environ, GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="test@example.invalid",
                   GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="test@example.invalid")
        subprocess.check_call(["git", "-C", str(self.src), "commit", "-qm", "fixture"], env=env)
        self.revision = manifest.git(self.src, "rev-parse", "HEAD").decode().strip()
        (self.build / "executable").write_bytes(b"executable")
        self.original = manifest.make_manifest(self.src, self.build, self.revision)

    def tearDown(self):
        self.tmp.cleanup()

    def check_rejected(self):
        with self.assertRaises((ValueError, FileNotFoundError)):
            manifest.make_manifest(self.src, self.build, self.revision)

    def test_tracked_and_index_changes_rejected(self):
        (self.src / "source.F90").write_text("changed\n")
        self.check_rejected()
        subprocess.check_call(["git", "-C", str(self.src), "add", "source.F90"])
        self.check_rejected()

    def test_untracked_and_ignored_source_rejected(self):
        (self.src / "untracked.F90").write_text("source\n")
        self.check_rejected()
        (self.src / "untracked.F90").unlink()
        (self.src / "hidden.ignored").write_text("source\n")
        self.check_rejected()

    def test_wrapper_is_not_an_exemption_in_source(self):
        content = "[ECMWF-INFO -sbatch] - This is the ECMWF jobfilter\n"
        (self.results / "ecsbatch.log.None").write_text(content)
        self.assertEqual(self.original, manifest.make_manifest(self.src, self.build, self.revision))
        (self.src / "ecsbatch.log.None").write_text(content)
        self.check_rejected()
        (self.src / "ecsbatch.log.None").write_text("module arbitrary_source\nend module\n")
        self.check_rejected()

    def test_build_file_change_addition_and_deletion_detected(self):
        exe = self.build / "executable"
        exe.write_bytes(b"modified")
        self.assertNotEqual(self.original, manifest.make_manifest(self.src, self.build, self.revision))
        exe.write_bytes(b"executable")
        extra = self.build / "extra.o"
        extra.write_bytes(b"object")
        self.assertNotEqual(self.original, manifest.make_manifest(self.src, self.build, self.revision))
        extra.unlink()
        exe.unlink()
        self.check_rejected()

    def test_command_verifies_manifest_and_digest(self):
        target = self.results / "manifest.json"
        base = [sys.executable, spec.origin, "--source", str(self.src), "--build", str(self.build),
                "--revision", self.revision, "--manifest", str(target)]
        subprocess.check_call(base[:2] + ["create"] + base[2:])
        digest = hashlib.sha256(target.read_bytes()).hexdigest()
        command = base[:2] + ["verify"] + base[2:] + ["--digest", digest]
        subprocess.check_call(command)
        (self.build / "executable").write_bytes(b"corrupt")
        self.assertNotEqual(0, subprocess.call(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        (self.build / "executable").write_bytes(b"executable")
        target.write_bytes(target.read_bytes() + b" ")
        self.assertNotEqual(0, subprocess.call(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))

    def test_wrong_commit_rejected(self):
        with self.assertRaises(ValueError):
            manifest.make_manifest(self.src, self.build, "0" * 40)


if __name__ == "__main__":
    unittest.main(verbosity=2)
