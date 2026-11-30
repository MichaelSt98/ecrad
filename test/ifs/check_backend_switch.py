#!/usr/bin/env python3
"""Compare a switching run with independent, backend-specific references.

Run the backend_switch test, the native CPU IFS driver with its CPU namelist,
and the legacy GPU IFS driver with the GPU namelist and identical input/range.
The test writes its CPU net fluxes as a Fortran-order stream; its NetCDF output
contains the final GPU result. Inactive columns are intentionally ignored.
"""

import argparse
from pathlib import Path

import numpy as np
import xarray as xr

from check_gpu_blocking import compare


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cpu-reference", type=Path, required=True)
    parser.add_argument("--gpu-reference", type=Path, required=True)
    parser.add_argument("--cpu-stream", type=Path, required=True)
    parser.add_argument("--switch-output", type=Path, required=True)
    parser.add_argument("--precision", choices=("sp", "dp"), required=True)
    parser.add_argument("--first", type=int, default=5)
    parser.add_argument("--last", type=int, default=29)
    args = parser.parse_args()
    if args.first < 1 or args.last < args.first:
        parser.error("invalid active range")

    names = ("flux_net_lw", "flux_net_sw", "flux_net_lw_clear", "flux_net_sw_clear")
    dtype = np.float32 if args.precision == "sp" else np.float64
    cpu_differences = []
    with xr.open_dataset(args.cpu_reference) as ref:
        ncol = args.last - args.first + 1
        nlev = ref.sizes["half_level"]
        values = np.fromfile(args.cpu_stream, dtype=dtype)
        if values.size != len(names) * ncol * nlev:
            raise AssertionError(f"Unexpected CPU stream length: {values.size}")
        for index, name in enumerate(names):
            start = index * ncol * nlev
            actual = values[start:start + ncol * nlev].reshape((ncol, nlev), order="F")
            expected = ref[name].isel(column=slice(args.first - 1, args.last)).values
            if not np.all(np.isfinite(actual)) or not np.all(np.isfinite(expected)):
                raise AssertionError(f"Non-finite CPU output in {name}")
            error = float(np.max(np.abs(actual - expected)))
            print(f"CPU {name}: maximum absolute difference {error:.9g}")
            if error != 0:
                cpu_differences.append(name)

    errors = compare(args.gpu_reference, args.switch_output, args.first, args.last, 0.0, 0.0)
    print(f"GPU: {len(errors)} saved variables match the legacy GPU reference exactly")
    if cpu_differences:
        raise AssertionError("CPU fields differ from native reference: " + ", ".join(cpu_differences))


if __name__ == "__main__":
    main()
