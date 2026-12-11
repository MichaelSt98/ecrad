"""Test the private SP two-stream scalar on the host at and around k*mu0 = 1."""

# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.

import argparse
from decimal import Decimal as D, localcontext
import math
from pathlib import Path
import struct
import subprocess


def f32(x):
    return struct.unpack("f", struct.pack("f", x))[0]


def reference(mu, od, ssa, asym):
    """Original expression in high precision; explicit analytic limit at x=1."""
    with localcontext() as ctx:
        ctx.prec = 70
        mu, od, ssa, asym = map(D.from_float, (mu, od, ssa, asym))
        f = D(".75") * asym
        g1, g2 = 2 - ssa * (D("1.25") + f), ssa * (D(".75") - f)
        g3 = D(".5") - mu*f
        g4 = 1 - g3
        a1, a2 = g1*g4 + g2*g3, g1*g3 + g2*g4
        k = ((g1-g2)*(g1+g2)).sqrt()
        x, t = k*mu, od/mu
        e, b = (-k*od).exp(), (-t).exp()
        scale = 1/(k + g1 + (k-g1)*e*e)
        if x == 1:
            r = ((a2+k*g3)*(1-e*e) - 2*k*(mu*a2-g3)*t*e*e)/2
            d = (2*k*(g4+mu*a1)*t*e - e*(a1-k*g4)*(1-e*e))/2
        else:
            r = ((1-x)*(a2+k*g3) - (1+x)*(a2-k*g3)*e*e - 2*k*e*(g3-a2*mu)*b)/(1-x*x)
            d = (2*k*e*(g4+a1*mu) - b*((1+x)*(a1+k*g4) - (1-x)*(a1-k*g4)*e*e))/(1-x*x)
        ceiling = mu*(1-b)
        r = max(0, min(mu*ssa*scale*r, ceiling))
        d = max(0, min(mu*ssa*scale*d, ceiling-r))
        return x, (float(g2*(1-e*e)*scale), float(2*k*e*scale), float(r), float(d), float(b))


def cases():
    # First family permits an exactly representable resonance; the second
    # also exercises nonzero diffuse backscatter. Sample either side of the
    # stable-branch cutoff and span both divided-difference evaluation paths.
    for ssa, asym, offsets in (
        (.5, 1., (0., -2**-24, -1e-5, -.0099, -.0101)),
        (.45, .35, (-.0101, -.0099, -.001, -1e-5, -2**-24, 0.,
                    2**-24, 1e-5, .001, .0099, .0101)),
    ):
        ssa, asym = map(f32, (ssa, asym))
        k = ((2*(1-ssa))*(2-(.5+1.5*asym)*ssa))**.5
        for offset in offsets:
            mu = f32((1+offset)/k)
            for od in (0., 1e-9, 1e-6, .0016289516, .03, .12, 1., 10., 1000.):
                yield mu, f32(od), ssa, asym


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New directory for the extracted Fortran and test executable")
    parser.add_argument("--source", type=Path,
                        default=Path(__file__).resolve().parent / "radiation" / "radiation_two_stream.F90")
    parser.add_argument("--compiler", default="gfortran")
    args = parser.parse_args()
    text = args.source.read_text()
    start = text.index("  subroutine calc_ref_trans_sw_scalar_omp(")
    ending = "  end subroutine calc_ref_trans_sw_scalar_omp"
    end = text.index(ending, start) + len(ending)
    args.output.mkdir()
    source = args.output / "sw-limit.F90"
    source.write_text("""
module layer
  use iso_fortran_env, only: real32, real64
  implicit none
  integer, parameter :: jprb=real32, jprd=real64
contains
""" + text[start:end] + """
end module layer

program sw_limit
  use layer
  implicit none
  integer :: n, i
  real(jprb), allocatable :: inputs(:,:), outputs(:,:)
  read(*,*) n
  allocate(inputs(4,n), outputs(5,n))
  do i=1,n
    read(*,*) inputs(:,i)
  end do
  do i=1,n
    call calc_ref_trans_sw_scalar_omp(inputs(1,i), inputs(2,i), inputs(3,i), inputs(4,i), &
      outputs(1,i), outputs(2,i), outputs(3,i), outputs(4,i), outputs(5,i))
  end do
  do i=1,n
    write(*,'(5es25.16e3)') outputs(:,i)
  end do
end program sw_limit
""")
    exe = args.output / "sw-limit"
    flags = ["-O3", "-DPARKIND1_SINGLE"]
    subprocess.run([args.compiler, *flags, str(source.resolve()), "-o", str(exe.resolve())],
                   cwd=args.output, check=True)
    inputs = list(cases())
    stdin = str(len(inputs)) + "\n" + "\n".join(" ".join(map(str, v)) for v in inputs)
    completed = subprocess.run([str(exe.resolve())], input=stdin, universal_newlines=True,
                               stdout=subprocess.PIPE, check=True)
    lines = completed.stdout.splitlines()
    if len(lines) != len(inputs):
        raise SystemExit(f"Expected {len(inputs)} results, got {len(lines)}")
    exact = 0
    errors = dict.fromkeys(("stable", "legacy"), 0.)
    for inp, line in zip(inputs, lines):
        x, expected = reference(*inp)
        exact += x == 1
        group = "stable" if abs(x-1) < D(".01") else "legacy"
        actual = list(map(float, line.split()))
        if len(actual) != 5 or not all(map(math.isfinite, actual)):
            raise SystemExit(f"Invalid coefficients for {inp}: {actual}")
        error = max(abs(a-b) for a, b in zip(actual, expected))
        limit = 5e-7 if group == "stable" else 1e-5
        if error > limit:
            raise SystemExit(f"Coefficient error {error:.6g} > {limit:.6g} at k*mu0={x}: {inp}")
        errors[group] = max(error, errors[group])
    if exact != 9:
        raise SystemExit(f"Expected 9 exact resonances, got {exact}")
    print(f"{len(inputs)} cases, {exact} at exact resonance; max fractional errors {errors}")


if __name__ == "__main__":
    main()
