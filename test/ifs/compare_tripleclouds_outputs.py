#!/usr/bin/env python3
"""Report finite values and maximum absolute CPU/GPU output differences.

This is a diagnostic, not a replacement for the existing nccmp tolerances.
"""
import argparse
import json

import netCDF4
import numpy as np


def compare(reference, candidate):
    with netCDF4.Dataset(reference) as ref, netCDF4.Dataset(candidate) as out:
        if set(ref.variables) != set(out.variables):
            raise ValueError("Output variable names differ")
        report = {}
        for name, variable in ref.variables.items():
            if not np.issubdtype(variable.dtype, np.number):
                continue
            x = np.ma.asarray(variable[:])
            y = np.ma.asarray(out[name][:])
            if x.shape != y.shape or not np.array_equal(
                np.ma.getmaskarray(x), np.ma.getmaskarray(y)
            ):
                raise ValueError(f"{name}: output shapes or masks differ")
            delta = np.ma.asarray(np.ma.abs(x.astype(np.float64) - y.astype(np.float64)))
            finite = bool(np.all(np.isfinite(y.compressed())))
            report[name] = {
                "max_abs_difference": float(delta.max()) if delta.count() else None,
                "finite": finite,
            }
            if not finite:
                raise ValueError(f"{name}: non-finite candidate output")
        return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference")
    parser.add_argument("candidate")
    args = parser.parse_args()
    print(json.dumps(compare(args.reference, args.candidate), indent=2, sort_keys=True))
