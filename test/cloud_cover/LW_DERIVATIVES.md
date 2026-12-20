# LW derivative contract and scope

The three public `calc_lw_derivatives_*` procedures write only row `icol`;
the other rows retain their values and definedness. Their incoming active
row is not read. `modify_lw_derivatives_ica` does read that row. The three
calculation dummies now have `intent(inout)` rather than `intent(out)`.
Although the argument lists are unchanged, INTENT is a Fortran procedure
characteristic: downstream users must rebuild modules and check procedure
pointer or other explicit-interface compatibility.

The native solvers pass a singleton-column section with dummy index one, so
the derivative pointer itself can have a non-one lower column bound. Such
sections can be strided and a compiler may create argument temporaries; this
change makes no concurrency or zero-copy guarantee. With derivatives enabled,
the native solver still requires an associated, valid derivative pointer.
The reverse path tolerates an absent caller pointer by retaining the result
only in its own temporary; this does not establish native null-pointer support.

Tests keep all other flux arrays globally based. Whole-flux block-sized
storage has a separate open issue; see `KNOWN_ISSUES.md`. The finite-difference
check uses one spectral point, fixed spectral shape, positive surface flux,
unit surface emissivity, and no LW scattering; it is not a generic skin
temperature derivative validation.

## Fixed-shape finite-difference experiment

The test uses symmetric skin-temperature perturbations of 4, 2, 1, 0.5,
and 0.25 K. It divides the change in each upwelling flux by the change in
surface upwelling flux, checks that the latter is positive and exceeds 32
machine epsilons of the surface-flux scale, and prints the maximum absolute
and relative errors and the minimum relative denominator for every solver
and step. McICA is reseeded for every call. All values are checked finite;
the existing absolute gate is 0.002, not a generic relative-error gate.

In exploratory GNU 15.2 and ifort 2021.4 Debug runs, the maxima over those
five steps were as follows (absolute / relative):

| Solver | DP | SP |
| --- | ---: | ---: |
| Cloudless | 1.03e-14 / 7.44e-14 | 7.16e-6 / 3.07e-5 |
| Homogeneous | 7.47e-15 / 7.94e-14 | 3.34e-6 / 8.94e-5 |
| Tripleclouds | 3.08e-14 / 5.67e-13 | 2.52e-5 / 2.79e-4 |
| SPARTACUS | 3.08e-14 / 5.67e-13 | 2.04e-5 / 3.40e-4 |
| McICA | 1.62e-14 / 2.90e-13 | 1.16e-5 / 1.34e-4 |

This fixed-shape ratio is analytically linear in surface flux; it has no
generic temperature-truncation convergence trend. In these runs, reducing the
step generally increased cancellation error, and the smallest relative
surface-flux gap was about 0.00687. The complete per-step results are printed
by the test. An earlier, much more opaque homogeneous-cloud fixture produced
an approximately 1.5e-41 DP upper-level derivative while the subtracted flux
change rounded to zero (100% relative error); its SP derivative underflowed.
That exploratory failure is retained in the session logs. The present test
uses a thinner, cloud-consistent fixture to make the numerical oracle useful,
and does not claim that tiny relative errors are measurable in opaque cases.
