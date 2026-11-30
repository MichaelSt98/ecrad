"""Local checks for seed staging, exact comparisons and node makespan."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

import netCDF4
import numpy as np

spec = importlib.util.spec_from_file_location(
    "mcica_node", Path(__file__).with_name("benchmark_rrtmg_mcica_node.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


class McicaNodeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.input = self.root / "input.nc"
        with netCDF4.Dataset(self.input, "w") as d:
            d.createDimension("column", 11)
            d.createDimension("level", 2)
            d.createVariable("flux_net_lw", "f8", ("column", "level"))[:] = np.arange(22).reshape(11, 2)

    def tearDown(self):
        self.tmp.cleanup()

    def test_global_seeds_survive_sharding(self):
        full = self.root / "full.nc"
        bench.clone(self.input, full, add_seeds=True)
        shards = [self.root / f"shard-{i}.nc" for i in range(2)]
        bench.clone(full, shards[0], 0, 3)
        bench.clone(full, shards[1], 3, 11)
        self.assertTrue(all(value == 0 for value in bench.compare(full, shards).values()))
        with netCDF4.Dataset(shards[1]) as d:
            np.testing.assert_array_equal(d["iseed"][:], np.arange(4, 12))

    def test_explicit_seeds_not_reinitialized(self):
        with netCDF4.Dataset(self.input, "a") as d:
            d.createVariable("iseed", "i4", ("column",))[:] = np.arange(11)*7
        full = self.root / "full.nc"
        bench.clone(self.input, full, add_seeds=True)
        with netCDF4.Dataset(full) as d:
            np.testing.assert_array_equal(d["iseed"][:], np.arange(11)*7)

    def test_exact_gate_rejects_changed_flux(self):
        out = self.root / "changed.nc"
        bench.clone(self.input, out)
        with netCDF4.Dataset(out, "a") as d:
            d["flux_net_lw"][0, 0] = 0.01
        with self.assertRaisesRegex(ValueError, "difference"):
            bench.compare(self.input, [out])
        self.assertEqual(bench.compare(self.input, [out], exact=False)["flux_net_lw"], 0.01)

    def test_nonfinite_rejected_even_in_report_mode(self):
        out = self.root / "bad.nc"
        bench.clone(self.input, out)
        with netCDF4.Dataset(out, "a") as d:
            d["flux_net_lw"][0, 0] = np.nan
        with self.assertRaisesRegex(ValueError, "nonfinite"):
            bench.compare(self.input, [out], exact=False)

    def test_makespan_includes_start_skew_and_drops_warmup(self):
        paths = [self.root / f"rank-{rank}.log" for rank in range(2)]
        paths[0].write_text("PERF_BOUNDS 1 0 10 1000\nPERF_BOUNDS 2 1000 1100 1000\n")
        paths[1].write_text("PERF_BOUNDS 1 0 10 1000\nPERF_BOUNDS 2 1020 1140 1000\n")
        self.assertEqual(bench.timing(paths, 2), [0.14])
        paths[1].write_text("PERF_BOUNDS 1 0 10 1000\n")
        with self.assertRaisesRegex(ValueError, "incomplete"):
            bench.timing(paths, 2)


if __name__ == "__main__":
    unittest.main()
