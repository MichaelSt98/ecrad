"""Local orchestration checks; actual DP/SP GPU validation runs separately."""
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

import netCDF4

spec = importlib.util.spec_from_file_location(
    "solver_batches", Path(__file__).parent / "ifs/check_gpu_solver_batches.py")
batches = importlib.util.module_from_spec(spec)
spec.loader.exec_module(batches)


class SolverBatchTest(unittest.TestCase):
    def test_full_and_partial_tiles_both_precisions(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / "input.nc"
            with netCDF4.Dataset(source, "w") as ds:
                ds.createDimension("column", 4241)
                ds.createVariable("flux_net_lw", "f8", ("column",))[:] = 1.0
            config = root / "config.nam"
            config.write_text("nblocksize=32,\nnrepeat=3,\nnwarmup=1,\n")
            output = root / "results"
            argv = ["check", "--baseline-build", str(root / "old"),
                    "--candidate-build", str(root / "new"), "--config", str(config),
                    "--input", str(source), "--output", str(output)]
            requests = []

            def run(command, **kwargs):
                requests.append((command[0], kwargs["env"]["ECRAD_FULL_BATCH_SIZE"]))
                shutil.copyfile(source, command[-1])
                kwargs["stdout"].write("Writing NetCDF file\n")

            with patch.object(sys, "argv", argv), \
                 patch.object(batches.bench, "executable_fingerprints",
                              side_effect=lambda p: {str(p): "frozen"}), \
                 patch.object(batches.subprocess, "run", side_effect=run), \
                 patch("builtins.print"):
                batches.main()
            report = json.loads((output / "results.json").read_text())
            self.assertTrue(report["completed"])
            self.assertEqual(len(requests), 8)
            self.assertEqual([count for _, count in requests], ["256", "64", "65", "256"] * 2)
            self.assertEqual(report["runs"][-1]["max_active_execution_columns"], 4241)
            self.assertEqual(report["fingerprints"], report["fingerprints_after"])


if __name__ == "__main__":
    unittest.main()
