"""Local tests for the full-node benchmark's sharding and timing accounting."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

import netCDF4
import numpy as np

spec = importlib.util.spec_from_file_location(
    "benchmark_node", Path(__file__).with_name("benchmark_tripleclouds_node.py")
)
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class BenchmarkNodeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.source = self.root / "input.nc"
        with netCDF4.Dataset(self.source, "w") as ds:
            ds.createDimension("column", 11)
            ds.createDimension("level", 2)
            ds.createVariable("flux_net_lw", "f8", ("column", "level"))[:] = np.arange(22).reshape(11, 2)
            ds.createVariable("transposed", "f8", ("level", "column"))[:] = np.arange(22).reshape(2, 11)
            ds.createVariable("scalar", "f8")[...] = 4.0
            ds.createVariable("levels", "i4", ("level",))[:] = [1, 2]

    def tearDown(self):
        self.tmp.cleanup()

    def test_disjoint_shards_cover_all_columns(self):
        paths, ncol = benchmark.shard_input(self.source, self.root, 4)
        self.assertEqual(ncol, 11)
        self.assertTrue(all(v == 0 for v in benchmark.compare(self.source, paths).values()))
        with netCDF4.Dataset(paths[0]) as ds:
            self.assertEqual(len(ds.dimensions["column"]), 2)

    def test_numerical_gate_rejects_degradation(self):
        paths, _ = benchmark.shard_input(self.source, self.root, 4)
        with netCDF4.Dataset(paths[2], "r+") as ds:
            ds["flux_net_lw"][0, 0] += 1.0
        with self.assertRaisesRegex(ValueError, "exceeds benchmark limit"):
            benchmark.compare(self.source, paths)

    def test_nonfinite_output_rejected(self):
        paths, _ = benchmark.shard_input(self.source, self.root, 4)
        with netCDF4.Dataset(paths[1], "r+") as ds:
            ds["flux_net_lw"][0, 0] = np.nan
        with self.assertRaisesRegex(ValueError, "non-finite"):
            benchmark.compare(self.source, paths)

    def test_node_makespan_includes_start_skew(self):
        paths = [self.root / "rank0.log", self.root / "rank1.log"]
        paths[0].write_text("PERF_BOUNDS 1 0 100 10\nPERF_BOUNDS 2 1000 1040 10\n")
        paths[1].write_text("PERF_BOUNDS 1 0 100 10\nPERF_BOUNDS 2 1002 1050 10\n")
        result = benchmark.timing(paths, 2)
        self.assertEqual(result, [{"seconds": 5.0, "start_skew_seconds": 0.2}])

    def test_missing_rank_iteration_rejected(self):
        path = self.root / "rank.log"
        path.write_text("PERF_BOUNDS 1 0 100 10\n")
        with self.assertRaisesRegex(ValueError, "missing synchronized benchmark"):
            benchmark.timing([path], 2)


if __name__ == "__main__":
    unittest.main()
