"""Local tests for the full-node benchmark's sharding and timing accounting."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import netCDF4
import numpy as np

spec = importlib.util.spec_from_file_location(
    "benchmark_node", Path(__file__).with_name("benchmark_tripleclouds_node.py")
)
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class BenchmarkNodeTest(unittest.TestCase):
    def test_gpu_only_tile_sweep_keeps_logical_32(self):
        self.assertEqual(benchmark.benchmark_cases(True, [256, 512, 1024, 2048]),
                         [("gpu", [(32, 8), (32, 16), (32, 32), (32, 64)])])
        self.assertEqual(benchmark.benchmark_cases()[0], ("cpu", [(8, 0), (32, 0)]))

    def test_invalid_execution_tiles_rejected(self):
        for tiles in ([0], [-32], [33], [1024, 1024]):
            with self.assertRaises(ValueError):
                benchmark.benchmark_cases(True, tiles)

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

    def test_fingerprints_include_loaded_radiation_library(self):
        binary = self.root / "driver"
        library = self.root / "libecrad.dp.so"
        binary.write_bytes(b"executable")
        library.write_bytes(b"original library")
        listing = f"libecrad.dp.so => {library} (0x123)\n"
        with patch.object(benchmark.subprocess, "check_output", return_value=listing):
            before = benchmark.executable_fingerprints(binary)
            library.write_bytes(b"changed library")
            after = benchmark.executable_fingerprints(binary)
        self.assertEqual(before[str(binary)], after[str(binary)])
        self.assertNotEqual(before[str(library)], after[str(library)])

    def test_disjoint_shards_cover_all_columns(self):
        paths, ncol = benchmark.shard_input(self.source, self.root, 4)
        self.assertEqual(ncol, 11)
        self.assertTrue(all(v == 0 for v in benchmark.compare(self.source, paths).values()))
        with netCDF4.Dataset(paths[0]) as ds:
            self.assertEqual(len(ds.dimensions["column"]), 2)

    def test_sp_reporting_keeps_nonflux_checks(self):
        paths, _ = benchmark.shard_input(self.source, self.root, 1)
        with netCDF4.Dataset(paths[0], "r+") as ds:
            ds["flux_net_lw"][:] += .01
        errors = benchmark.compare(self.source, paths, enforce_flux_tolerances=False)
        self.assertGreater(errors["flux_net_lw"], .009)
        with netCDF4.Dataset(paths[0], "r+") as ds:
            ds["levels"][0] = 99
        with self.assertRaisesRegex(ValueError, "levels"):
            benchmark.compare(self.source, paths, enforce_flux_tolerances=False)

    def test_numerical_gate_rejects_degradation(self):
        paths, _ = benchmark.shard_input(self.source, self.root, 4)
        with netCDF4.Dataset(paths[2], "r+") as ds:
            ds["flux_net_lw"][0, 0] += 1.0
        with self.assertRaisesRegex(ValueError, "exceeds benchmark limit"):
            benchmark.compare(self.source, paths)

    def test_exact_resident_comparison_rejects_subtolerance_change(self):
        paths, _ = benchmark.shard_input(self.source, self.root, 1)
        benchmark.compare(self.source, paths, exact=True)
        with netCDF4.Dataset(paths[0], "r+") as ds:
            ds["flux_net_lw"][0, 0] += 1.e-6
        benchmark.compare(self.source, paths)
        with self.assertRaisesRegex(ValueError, "flux_net_lw.*limit 0"):
            benchmark.compare(self.source, paths, exact=True)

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

    def test_gpu_binding_uses_topology_not_rank_order(self):
        topo = ("GPU0 GPU1 GPU2 GPU3 CPU Affinity NUMA Affinity GPU NUMA ID\n"
                "GPU0 X NV4 NV4 NV4 32-63,160-191 1 N/A\n"
                "GPU1 NV4 X NV4 NV4 0-31,128-159 0 N/A\n"
                "GPU2 NV4 NV4 X NV4 96-127,224-255 3 N/A\n"
                "GPU3 NV4 NV4 NV4 X 64-95,192-223 2 N/A\n")
        self.assertEqual(benchmark.select_gpu_cores(list(range(128)), topo, [0, 1, 2, 3]),
                         [32, 0, 96, 64])
        self.assertEqual(benchmark.select_gpu_cores(list(range(128)), topo, [1, 0, 3, 2]),
                         [0, 32, 64, 96])

    def test_rocm_binding_uses_allowed_local_cores(self):
        topo = ("GPU[0]\t: (Topology) Numa Node: 1\n"
                "GPU[0]\t: (Topology) Numa Affinity: 1\n"
                "GPU[1]\t: (Topology) Numa Affinity: 5\n")
        nodes = {0: 0, 16: 1, 17: 1, 144: 5}
        self.assertEqual(benchmark.select_rocm_gpu_cores([0, 16, 17, 144], topo, nodes, [0, 1]), [16, 144])
        with self.assertRaisesRegex(ValueError, "local to ROCm GPU 1"):
            benchmark.select_rocm_gpu_cores([0, 16, 17], topo, nodes, [0, 1])


if __name__ == "__main__":
    unittest.main()
