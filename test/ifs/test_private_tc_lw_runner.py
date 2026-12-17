#!/usr/bin/env python3
"""Exercise the actual batch script's integrity failures without a GPU."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

RUNNER = Path(__file__).with_name("private_tripleclouds_lw_gpu.sbatch").resolve()


class RunnerControls(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="tc-lw-runner-")
        self.root = Path(self.tmp.name)
        self.src, self.build, self.reference, self.results = [self.root / p for p in
                                                               ("src", "build", "reference", "results")]
        for directory in (self.src, self.build, self.reference, self.results):
            directory.mkdir()
        helper = self.src / "test/ifs/private_tc_lw_manifest.py"
        helper.parent.mkdir(parents=True)
        self.marker = self.results / "helper-called"
        helper.write_text("from pathlib import Path\nimport sys\n"
                          "p=Path({!r})\n".format(str(self.marker)) +
                          "with p.open('a') as f: f.write('called\\n')\n"
                          "sys.exit(23)\n")
        self.helper_sha = hashlib.sha256(helper.read_bytes()).hexdigest()
        self.manifest = self.results / "manifest.json"
        self.manifest.write_text("{}\n")

    def tearDown(self):
        self.tmp.cleanup()

    def run_job(self, helper_sha):
        args = [str(RUNNER), str(self.src), str(self.build), str(self.reference), str(self.results),
                str(self.manifest), "0" * 64, helper_sha, "0" * 40]
        env = dict(os.environ, SLURM_JOB_ID="synthetic", PYTHONDONTWRITEBYTECODE="1")
        # Site module initialization is unrelated to these preflight checks.
        return subprocess.run(["bash", "-c", "module() { :; }; export -f module; exec bash \"$@\"", "bash"] + args,
                              cwd=str(self.results), env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def test_bad_helper_hash_cannot_call_helper_even_in_exit_trap(self):
        result = self.run_job("0" * 64)
        self.assertNotEqual(0, result.returncode)
        self.assertFalse(self.marker.exists())
        out = self.results / "private-tc-lw-synthetic"
        for name in ("integrity-before.log", "integrity-after.log"):
            log = (out / name).read_text()
            self.assertIn("FAILED", log)
            self.assertNotIn("PASS verify", log)
        self.assertIn(b"integrity check failed", result.stderr)

    def test_verified_helper_failure_propagates_through_exit_trap(self):
        result = self.run_job(self.helper_sha)
        self.assertNotEqual(0, result.returncode)
        self.assertEqual(["called", "called"], self.marker.read_text().splitlines())
        self.assertIn(b"integrity check failed", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
