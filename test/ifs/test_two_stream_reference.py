"""Checks for the high-precision direct-beam diagnostic."""

import unittest
from decimal import Decimal, localcontext

from two_stream_reference import direct_beam


class DirectBeamReferenceTest(unittest.TestCase):
    def test_captured_near_singular_layer(self):
        with localcontext() as ctx:
            ctx.prec = 70
            reflected, transmitted = direct_beam(
                Decimal("0.70560199022293091"),
                Decimal("0.00030228283139877021"),
                Decimal("0.38877150416374207"),
                Decimal("0.27947169542312622"),
            )
            self.assertLess(abs(reflected - Decimal("0.0000413633930553133")), Decimal("1e-19"))
            self.assertLess(abs(transmitted - Decimal("0.0000761086819296490")), Decimal("1e-19"))

    def test_zero_scattering(self):
        with localcontext() as ctx:
            ctx.prec = 70
            reflected, transmitted = direct_beam(
                Decimal("0.7"), Decimal("0.3"), Decimal(0), Decimal("0.2")
            )
            self.assertEqual(reflected, 0)
            self.assertEqual(transmitted, 0)

    def test_zero_depth(self):
        with localcontext() as ctx:
            ctx.prec = 70
            reflected, transmitted = direct_beam(
                Decimal("0.7"), Decimal(0), Decimal("0.4"), Decimal("0.2")
            )
            self.assertLess(abs(reflected), Decimal("1e-65"))
            self.assertLess(abs(transmitted), Decimal("1e-65"))


if __name__ == "__main__":
    unittest.main()
