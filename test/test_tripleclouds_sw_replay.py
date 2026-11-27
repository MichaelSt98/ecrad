import unittest
from pathlib import Path
import tempfile

from benchmark_tripleclouds_sw_replay import direct_gpu_times, replay_slope


class ReplaySlopeTest(unittest.TestCase):
    def test_linear_cost(self):
        cost = replay_slope([(5, .32), (1, .12), (3, .22)])
        self.assertAlmostEqual(cost["seconds_per_extra_sw_solve"], .05)
        self.assertAlmostEqual(cost["intercept_seconds"], .07)
        self.assertAlmostEqual(cost["max_fit_residual_seconds"], 0)
        self.assertTrue(cost["passes_linearity_screen"])

    def test_nonlinearity_visible(self):
        cost = replay_slope([(1, .12), (3, .22), (5, .42)])
        self.assertGreater(cost["max_fit_residual_seconds"], .01)
        self.assertNotAlmostEqual(*cost["adjacent_slopes_seconds"])
        self.assertFalse(cost["passes_linearity_screen"])

    def test_direct_tile_timing(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "driver.log"
            log.write_text("SW_COMPONENT_SECONDS 3 .1 .3\nPERF_BOUNDS 1 0 1 100\n"
                           "SW_COMPONENT_SECONDS 3 .02 .05\nSW_COMPONENT_SECONDS 3 .01 .04\n"
                           "PERF_BOUNDS 2 1 2 100\n")
            rows = direct_gpu_times(log, 3, 2)
        self.assertEqual(len(rows), 1)
        self.assertAlmostEqual(rows[0]["first_solve_seconds"], .03)
        self.assertAlmostEqual(rows[0]["mean_solve_seconds"], .03)
        self.assertAlmostEqual(rows[0]["extra_solve_seconds"], .03)

    def test_repeated_counts_rejected(self):
        with self.assertRaises(ValueError):
            replay_slope([(1, .12), (1, .22), (3, .32)])


if __name__ == "__main__":
    unittest.main()
