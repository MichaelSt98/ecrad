#!/usr/bin/env python3
"""Synthetic controls for raw no-device diagnostics and launch rejection."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

CHECK = Path(__file__).with_name("private_tripleclouds_lw_no_device.cmake").resolve()


class NoDeviceControls(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="tc-lw-no-device-")
        self.root = Path(self.tmp.name)
        self.program = self.root / "fake-test"
        self.prefix = self.root / "raw"

    def tearDown(self):
        self.tmp.cleanup()

    def invoke(self, stdout, stderr, status):
        # Assert in the fake process that the wrapper forces launch tracing.
        self.program.write_text(
            "#!/usr/bin/env python3\nimport os,sys\n"
            "assert os.environ.get('NVCOMPILER_ACC_NOTIFY') == '1'\n"
            "sys.stdout.write({!r})\nsys.stderr.write({!r})\nsys.exit({})\n".format(stdout, stderr, status))
        self.program.chmod(0o755)
        env = dict(os.environ, NVCOMPILER_ACC_NOTIFY="0")
        result = subprocess.run(["cmake", "-DTEST_EXEC=" + str(self.program),
                                 "-DOUT_PREFIX=" + str(self.prefix), "-P", str(CHECK)],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        self.assertEqual(stdout, self.prefix.with_suffix(".stdout").read_text())
        self.assertEqual(stderr, self.prefix.with_suffix(".stderr").read_text())
        self.assertEqual(str(status), self.prefix.with_suffix(".status").read_text().strip())
        return result

    def test_expected_rejection_passes_and_preserves_raw_streams(self):
        result = self.invoke("raw stdout\n", "ERROR STOP device execution required\n", 1)
        self.assertEqual(0, result.returncode, result.stderr.decode())

    def test_launch_on_stdout_is_rejected(self):
        result = self.invoke("launch CUDA kernel fake\n", "device execution required\n", 1)
        self.assertNotEqual(0, result.returncode)
        self.assertIn(b"Unexpected CUDA kernel launch", result.stderr)

    def test_launch_on_stderr_is_rejected_case_insensitively(self):
        result = self.invoke("device execution required\n", "LaUnCh CUDA kernel fake\n", 1)
        self.assertNotEqual(0, result.returncode)
        self.assertIn(b"Unexpected CUDA kernel launch", result.stderr)

    def test_success_or_missing_diagnostic_cannot_pass(self):
        self.assertNotEqual(0, self.invoke("device execution required\n", "", 0).returncode)
        self.assertNotEqual(0, self.invoke("unexpected\n", "unrelated error\n", 1).returncode)


if __name__ == "__main__":
    unittest.main(verbosity=2)
