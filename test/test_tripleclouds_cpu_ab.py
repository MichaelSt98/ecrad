import unittest

from benchmark_tripleclouds_cpu_ab import pair_order, summarize_pairs


class CpuPairTest(unittest.TestCase):
    def test_order_alternates(self):
        self.assertEqual(pair_order(0), ["baseline", "current"])
        self.assertEqual(pair_order(1), ["current", "baseline"])

    def test_ratio_means_current_over_baseline(self):
        groups = [{"baseline": {"iterations": [{"seconds": 2.}, {"seconds": 2.}]},
                   "current": {"iterations": [{"seconds": 3.}, {"seconds": 3.}]}}]
        result = summarize_pairs(groups)
        self.assertEqual(result["median_paired_current_over_baseline"], 1.5)
        self.assertEqual(result["baseline_median_seconds"], 2.)
        self.assertEqual(result["current_median_seconds"], 3.)


if __name__ == "__main__":
    unittest.main()
