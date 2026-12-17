#!/usr/bin/env python3
"""Exercise submission argument generation with a fake sbatch."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SUBMIT = HERE / "private_tc_lw_submit.sh"


class SubmitControls(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="tc-lw-submit-")
        self.root = Path(self.tmp.name)
        self.src, self.build, self.reference, self.results, self.bin = [self.root / p for p in
            ("src", "build", "reference", "results", "bin")]
        for path in (self.src, self.build, self.reference, self.results, self.bin):
            path.mkdir()
        subprocess.check_call(["git", "init", "-q", str(self.src)])
        testdir = self.src / "test/ifs"
        testdir.mkdir(parents=True)
        shutil.copyfile(str(HERE / "private_tc_lw_manifest.py"), str(testdir / "private_tc_lw_manifest.py"))
        (testdir / "private_tripleclouds_lw_gpu.sbatch").write_text("#!/bin/sh\nexit 0\n")
        (self.src / "source.F90").write_text("source\n")
        (self.build / "executable").write_text("binary\n")
        subprocess.check_call(["git", "-C", str(self.src), "add", "."])
        env = dict(os.environ, GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="test@example.invalid",
                   GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="test@example.invalid")
        subprocess.check_call(["git", "-C", str(self.src), "commit", "-qm", "fixture"], env=env)
        self.revision = subprocess.check_output(["git", "-C", str(self.src), "rev-parse", "HEAD"]).decode().strip()
        self.capture = self.root / "sbatch-capture"
        fake = self.bin / "sbatch"
        fake.write_text('#!/bin/sh\nprintf "%s\\n" "$PWD" "$@" > "$SBATCH_CAPTURE"\necho Submitted fake job\n')
        fake.chmod(0o755)

    def tearDown(self):
        self.tmp.cleanup()

    def run_submit(self):
        env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ["PATH"],
                   SBATCH_CAPTURE=str(self.capture), PYTHONDONTWRITEBYTECODE="1")
        return subprocess.run(["bash", str(SUBMIT), str(self.src), str(self.build), str(self.reference),
                               str(self.results), self.revision], env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def test_computes_exact_digests_and_submits_from_results(self):
        result = self.run_submit()
        self.assertEqual(0, result.returncode, result.stderr.decode())
        args = self.capture.read_text().splitlines()
        self.assertEqual(str(self.results.resolve()), args[0])
        self.assertEqual(hashlib.sha256((self.results / "manifest.json").read_bytes()).hexdigest(), args[-3])
        self.assertEqual(hashlib.sha256((self.src / "test/ifs/private_tc_lw_manifest.py").read_bytes()).hexdigest(), args[-2])
        self.assertEqual(self.revision, args[-1])

    def test_modified_tracked_file_prevents_submission(self):
        (self.src / "source.F90").write_text("changed\n")
        self.assertNotEqual(0, self.run_submit().returncode)
        self.assertFalse(self.capture.exists())

    def test_untracked_file_prevents_submission(self):
        (self.src / "ecsbatch.log.None").write_text("source, not an exemption\n")
        self.assertNotEqual(0, self.run_submit().returncode)
        self.assertFalse(self.capture.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
