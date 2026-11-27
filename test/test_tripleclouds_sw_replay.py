import unittest

from benchmark_tripleclouds_sw_replay import replay_slope


class ReplaySlopeTest(unittest.TestCase):
    def test_linear_cost(self):
        cost = replay_slope([(5, .32), (1, .12), (3, .22)])
        self.assertAlmostEqual(cost["seconds_per_extra_sw_solve"], .05)
        self.assertAlmostEqual(cost["intercept_seconds"], .07)
        self.assertAlmostEqual(cost["max_fit_residual_seconds"], 0)

    def test_nonlinearity_visible(self):
        cost = replay_slope([(1, .12), (3, .22), (5, .42)])
        self.assertGreater(cost["max_fit_residual_seconds"], .01)
        self.assertNotAlmostEqual(*cost["adjacent_slopes_seconds"])

    def test_repeated_counts_rejected(self):
        with self.assertRaises(ValueError):
            replay_slope([(1, .12), (1, .22), (3, .32)])


if __name__ == "__main__":
    unittest.main()
