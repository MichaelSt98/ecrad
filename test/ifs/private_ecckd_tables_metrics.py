#!/usr/bin/env python3
"""Validate complete device-run traces and fixture-sized table metrics."""

import argparse
import json
import math
import re
from pathlib import Path


NEGATIVE = {f"{prefix}_stale_{state}" for prefix in ("aba", "planck_aba", "mean_aba") for state in ("a", "b")}
MARKERS = ("TABLE_DEVICE_EXECUTION_CONFIRMED", "TABLE_ABA_EXACT_CONTROLS_PASSED",
           "TABLE_PLANCK_ABA_EXACT_CONTROLS_PASSED", "TABLE_MEAN_ABA_EXACT_CONTROLS_PASSED")


def required_cases():
    planck = {f"planck_p{p}_r{r}" for p in (1, 2) for r in (1, 2)}
    solar = {f"solar_p{p}_r{r}_m{m}" for p in (1, 2) for r in (1, 2)
             for m in range(1, 2 if p == 1 else 4)}
    aba = {f"{prefix}_{suffix}" for prefix in ("aba", "planck_aba", "mean_aba")
           for suffix in ("a1", "stale_b", "b", "stale_a", "a2")}
    return planck | solar | aba


def validate(text, precision, lw_ng, sw_ng):
    bits = {"sp": 32, "dp": 64}[precision]
    tolerance = 2.0 ** (-18 if precision == "sp" else -47)
    rounding = 1.0e-5 if precision == "sp" else 1.0e-12
    if lw_ng <= 0 or sw_ng <= 0:
        raise ValueError("invalid fixture g-point counts")
    lines = text.splitlines()
    for marker in MARKERS:
        if lines.count(marker) != 1:
            raise ValueError(f"missing or duplicate marker: {marker}")
    trace = r"launch CUDA kernel\s+file=\S*radiation_ecckd_tables_acc\.F90(?:-pp\.f90)?\s+function="
    for kernel in (r"calc_planck_function_acc\b", r"calc_incoming_sw_acc line=59\b",
                   r"calc_incoming_sw_acc line=67\b"):
        if not re.search(trace + kernel, text):
            raise ValueError(f"missing named CUDA kernel: {kernel}")
    records = {}
    for line in lines:
        if not line.startswith("TABLE_METRIC,"):
            continue
        fields = [part.strip() for part in line.split(",")]
        if len(fields) != 10:
            raise ValueError(f"bad metric field count: {line}")
        _, name, bit_field, count_field, *numbers = fields
        if name in records or name not in required_cases():
            raise ValueError(f"duplicate or unknown metric: {name}")
        expected_count = lw_ng * 9 if name.startswith("planck_") else sw_ng * 4
        if int(bit_field) != bits or int(count_field) != expected_count:
            raise ValueError(f"invalid precision or fixture-derived active count: {name}")
        values = [float(number) for number in numbers]
        if not all(math.isfinite(value) and value >= 0.0 for value in values):
            raise ValueError(f"nonfinite/negative metric: {name}")
        max_abs, max_scaled, max_reference, max_actual, tol, floor = values
        if tol != tolerance or not math.isclose(floor, 1.0e-8, rel_tol=1.0e-7):
            raise ValueError(f"changed tolerance or scale floor: {name}")
        if (max_abs == 0.0) != (max_scaled == 0.0):
            raise ValueError(f"inconsistent zero absolute/scaled error: {name}")
        if max_abs > max_scaled * max(max_reference, floor) * (1.0 + rounding):
            raise ValueError(f"inconsistent absolute/scaled error: {name}")
        if max_abs * (1.0 + rounding) < max_scaled * floor:
            raise ValueError(f"inconsistent absolute error/floor: {name}")
        if abs(max_reference-max_actual) > max_abs * (1.0 + rounding) + rounding*floor:
            raise ValueError(f"inconsistent reference/device maxima: {name}")
        if name in NEGATIVE:
            if max_abs == 0.0 or max_scaled <= tol:
                raise ValueError(f"negative control not sensitive: {name}")
        elif max_scaled > tol * (1.0 + rounding):
            raise ValueError(f"unexpected numerical mismatch: {name}")
        records[name] = dict(count=int(count_field), max_abs=max_abs, max_scaled=max_scaled,
                             max_reference=max_reference, max_actual=max_actual, tolerance=tol, floor=floor)
    if set(records) != required_cases():
        raise ValueError(f"missing={sorted(required_cases()-set(records))}; extra={sorted(set(records)-required_cases())}")
    return records


def self_test():
    cases = sorted(required_cases())
    traces = ['launch CUDA kernel  file=/x/radiation_ecckd_tables_acc.F90-pp.f90 function='+k
              for k in ('calc_planck_function_acc line=26', 'calc_incoming_sw_acc line=59',
                        'calc_incoming_sw_acc line=67')]
    for precision, bits, exponent in (('sp', 32, -18), ('dp', 64, -47)):
        def row(name):
            count = 27 if name.startswith('planck_') else 20
            error = '0.01' if name in NEGATIVE else '0'
            return f'TABLE_METRIC,{name},{bits},{count},{error},{error},1,1,{2.0**exponent:.17e},1e-8'
        sample = '\n'.join([*traces, *MARKERS, *(row(name) for name in cases)])
        validate(sample, precision, 3, 5)
        bad_samples = (sample+'\n'+row(cases[0]), sample.replace(row('aba_b'), ''),
                       sample.replace(row('aba_b'), row('aba_b').replace(',0,0,', ',nan,0,')),
                       sample.replace(row('aba_stale_b'), row('aba_stale_b').replace(',0.01,0.01,', ',0,0.01,')),
                       sample.replace(row('aba_stale_b'), row('aba_stale_b').replace(',0.01,0.01,', ',0,0,')),
                       sample.replace(row('aba_b'), row('aba_b').replace(',0,0,1,1,', ',0,0,1,2,')),
                       sample.replace(MARKERS[0], ''), sample.replace(traces[0], ''),
                       sample.replace(traces[1], ''), sample.replace(traces[2], ''),
                       sample.replace(f',{bits},27,', f',{bits},26,'),
                       sample.replace(f',{bits},20,', f',{bits},19,'))
        for bad in bad_samples:
            try:
                validate(bad, precision, 3, 5)
            except (ValueError, KeyError):
                continue
            raise AssertionError('invalid metrics or run evidence were accepted')
    print('metrics validator controls passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('precision', nargs='?', choices=('sp', 'dp'))
    parser.add_argument('log', nargs='?', type=Path)
    parser.add_argument('--lw-ng', type=int)
    parser.add_argument('--sw-ng', type=int)
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif args.precision and args.log and args.lw_ng and args.sw_ng:
        print(json.dumps(validate(args.log.read_text(), args.precision, args.lw_ng, args.sw_ng), indent=2, sort_keys=True))
    else:
        parser.error('precision, log, --lw-ng and --sw-ng required')


if __name__ == '__main__':
    main()
