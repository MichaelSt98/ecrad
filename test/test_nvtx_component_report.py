import unittest

from nvtx_component_report import Range, assign_apis, prepare_ranges


class ComponentReportTest(unittest.TestCase):
    def test_exclusive_host_costs_sum_to_root(self):
        rows = [Range(0, 0, 100, 1, "ecrad_it"), Range(1, 10, 40, 1, "tc/a"),
                Range(2, 40, 90, 1, "tc/b"), Range(3, 50, 60, 1, "tc/b/child")]
        roots, selected, threads = prepare_ranges(rows, warmup=0)
        self.assertEqual(len(roots), 1)
        self.assertEqual([r.end-r.start-r.children_time for r in selected], [20, 30, 40, 10])
        owners = assign_apis([(55, 1, 10), (65, 1, 11), (95, 1, 12)], threads)
        self.assertEqual([owners[i].name for i in [10, 11, 12]], ["tc/b/child", "tc/b", "ecrad_it"])

    def test_warmup_and_other_threads_excluded(self):
        rows = [Range(0, 0, 100, 1, "ecrad_it"), Range(1, 100, 200, 1, "ecrad_it"),
                Range(2, 110, 120, 1, "tc/work"), Range(3, 110, 120, 2, "tc/other")]
        _, selected, _ = prepare_ranges(rows)
        self.assertEqual([r.key for r in selected], [1, 2])

    def test_crossing_ranges_rejected(self):
        rows = [Range(0, 0, 100, 1, "ecrad_it"), Range(1, 10, 50, 1, "tc/a"),
                Range(2, 40, 90, 1, "tc/b")]
        with self.assertRaisesRegex(ValueError, "Crossing"):
            prepare_ranges(rows, warmup=0)


if __name__ == "__main__":
    unittest.main()
