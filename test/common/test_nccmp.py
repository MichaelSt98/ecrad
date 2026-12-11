# (C) Copyright 2026- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# or does it submit to any jurisdiction.

import tempfile
import unittest
from pathlib import Path

import numpy as np
import xarray as xr

from nccmp import ecRADOutputError


class CompareOutputTest(unittest.TestCase):
    def compare(self, output, reference, threshold=0.0):
        with tempfile.TemporaryDirectory() as directory:
            output_file = Path(directory) / "output.nc"
            reference_file = Path(directory) / "reference.nc"
            for path, values in ((output_file, output), (reference_file, reference)):
                xr.Dataset({"flux_lw": ("column", values)}).to_netcdf(path)
            return ecRADOutputError(output_file, reference_file, threshold, 0.0).failures

    def test_finite_values_respect_threshold(self):
        self.assertFalse(self.compare([1.0, 2.0], [1.0, 2.1], 0.2))
        self.assertTrue(self.compare([1.0, 2.0], [1.0, 2.1], 0.05))

    def test_nonfinite_values_fail_on_either_side(self):
        for value in (np.nan, np.inf, -np.inf):
            for output, reference in (
                ([1.0, value], [1.0, 2.0]),
                ([1.0, 2.0], [1.0, value]),
                ([1.0, value], [1.0, value]),
            ):
                with self.subTest(output=output, reference=reference):
                    self.assertTrue(self.compare(output, reference))


if __name__ == "__main__":
    unittest.main()
