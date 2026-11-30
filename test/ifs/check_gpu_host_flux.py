#!/usr/bin/env python3
"""Compare a host-only GPU-algorithm run with its device run."""

import argparse
from pathlib import Path

import numpy as np
import xarray as xr


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", type=Path)
    parser.add_argument("device", type=Path)
    parser.add_argument("precision", choices=("sp", "dp"))
    args = parser.parse_args()
    flux_tolerance = 0.02 if args.precision == "sp" else 1.0e-8
    derivative_tolerance = 1.0e-5 if args.precision == "sp" else 1.0e-12
    with xr.open_dataset(args.host) as host, xr.open_dataset(args.device) as device:
        if set(host.data_vars) != set(device.data_vars):
            raise AssertionError("Host/device output variables differ")
        for name in host.data_vars:
            a, b = host[name], device[name]
            if a.dims != b.dims or a.shape != b.shape:
                raise AssertionError(f"Shape mismatch: {name}")
            if "column" in a.dims:
                a = a.isel(column=slice(4, 29))
                b = b.isel(column=slice(4, 29))
            if not np.issubdtype(a.dtype, np.number):
                continue
            if not np.isfinite(a.values).all() or not np.isfinite(b.values).all():
                raise AssertionError(f"Non-finite data: {name}")
            difference = float(np.max(np.abs(a.values - b.values)))
            tolerance = (flux_tolerance if name.startswith("flux_") else
                         derivative_tolerance if name == "lw_derivative" else 0.0)
            print(f"{name}: max difference {difference:.9g} (limit {tolerance:g})")
            if difference > tolerance:
                raise AssertionError(f"Host/device difference exceeds limit: {name}")


if __name__ == "__main__":
    main()
