#!/usr/bin/env python3
"""High-precision reference for the PIFM direct-beam layer equations.

Inputs are decimal representations of mu0, optical depth, single-scattering
albedo and asymmetry. This deliberately evaluates the original equations at
high precision; it is a diagnostic oracle, not a production implementation.
The removable singularity k*mu0=1 is approached symmetrically.
"""

import argparse
from decimal import Decimal, localcontext


def direct_beam(mu, tau, omega, asymmetry):
    """Return direct reflectance and direct-to-diffuse transmittance."""
    one = Decimal(1)
    factor = Decimal("0.75") * asymmetry
    g1 = 2 - omega * (Decimal("1.25") + factor)
    g2 = omega * (Decimal("0.75") - factor)
    g3 = Decimal("0.5") - mu * factor
    g4 = one - g3
    a1 = g1 * g4 + g2 * g3
    a2 = g1 * g3 + g2 * g4
    # Match the single-precision implementation's conservative-scattering
    # safeguard, but evaluate all other operations at reference precision.
    k_squared = max((g1 - g2) * (g1 + g2), Decimal("1e-6"))
    k = k_squared.sqrt()
    km = k * mu
    if km == one:
        if k_squared == Decimal("1e-6"):
            raise ValueError("singular point with active k safeguard has no guaranteed finite limit")
        raise ZeroDivisionError("direct-beam denominator is zero")
    e = (-k * tau).exp()
    e2 = e * e
    e0 = (-max(tau / mu, Decimal(0))).exp()
    normalizer = mu * omega / (k + g1 + (k - g1) * e2) / (one - km * km)
    reflected = normalizer * (
        (one - km) * (a2 + k * g3)
        - (one + km) * (a2 - k * g3) * e2
        - 2 * k * e * (g3 - a2 * mu) * e0
    )
    transmitted = normalizer * (
        2 * k * e * (g4 + a1 * mu)
        - e0 * ((one + km) * (a1 + k * g4)
                - (one - km) * (a1 - k * g4) * e2)
    )
    return reflected, transmitted


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mu0", type=Decimal)
    parser.add_argument("od", type=Decimal)
    parser.add_argument("ssa", type=Decimal)
    parser.add_argument("asymmetry", type=Decimal)
    args = parser.parse_args()
    if not (0 < args.mu0 <= 1 and args.od >= 0 and 0 <= args.ssa <= 1
            and -1 <= args.asymmetry <= 1):
        parser.error("expected 0 < mu0 <= 1, od >= 0, 0 <= ssa <= 1, -1 <= asymmetry <= 1")
    with localcontext() as ctx:
        ctx.prec = 70
        try:
            reflected, transmitted = direct_beam(args.mu0, args.od, args.ssa, args.asymmetry)
        except ZeroDivisionError:
            # This limit is valid when the k safeguard is inactive; if it is
            # active, the modified equations need not have a removable pole.
            # No floating-point value is perturbed in the production path.
            delta = Decimal("1e-25")
            low = direct_beam(args.mu0 - delta, args.od, args.ssa, args.asymmetry)
            high = direct_beam(args.mu0 + delta, args.od, args.ssa, args.asymmetry)
            reflected, transmitted = ((a + b) / 2 for a, b in zip(low, high))
        print("direct reflectance:               ", reflected)
        print("direct-to-diffuse transmittance:  ", transmitted)


if __name__ == "__main__":
    main()
