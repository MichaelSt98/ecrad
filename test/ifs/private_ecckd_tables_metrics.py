#!/usr/bin/env python3
"""Validate and summarize TABLE_METRIC records from one device test log."""

import argparse
import json
import math
from pathlib import Path


def required_cases():
    planck = {f"planck_p{p}_r{r}" for p in (1, 2) for r in (1, 2)}
    solar = {f"solar_p{p}_r{r}_m{m}" for p in (1, 2) for r in (1, 2)
             for m in range(1, 2 if p == 1 else 4)}
    aba = {"aba_a1", "aba_stale_b", "aba_b", "aba_stale_a", "aba_a2"}
    return planck | solar | aba


def validate(text, precision):
    bits = {"sp": 32, "dp": 64}[precision]
    tolerance = 2.0 ** (-18 if precision == "sp" else -47)
    negative = {"aba_stale_b", "aba_stale_a"}
    records = {}
    if text.splitlines().count("TABLE_ABA_EXACT_CONTROLS_PASSED") != 1:
        raise ValueError("missing or duplicate ABA exact-controls marker")
    for line in text.splitlines():
        if not line.startswith("TABLE_METRIC,"):
            continue
        fields = [part.strip() for part in line.split(",")]
        if len(fields) != 10:
            raise ValueError(f"bad metric field count: {line}")
        _, name, bit_field, count_field, *numbers = fields
        if name in records:
            raise ValueError(f"duplicate metric: {name}")
        if int(bit_field) != bits or int(count_field) <= 0:
            raise ValueError(f"invalid precision or active count: {name}")
        values = [float(number) for number in numbers]
        if not all(math.isfinite(value) and value >= 0.0 for value in values):
            raise ValueError(f"nonfinite/negative metric: {name}")
        max_abs, max_scaled, max_reference, max_actual, tol, floor = values
        if tol != tolerance or not math.isclose(floor, 1.0e-8, rel_tol=1.0e-7):
            raise ValueError(f"changed tolerance or scale floor: {name}")
        # The Fortran program tests the unrounded elementwise inequality.
        # Permit a rounding unit in the separately computed scaled maximum.
        if name in negative:
            if max_scaled <= tol:
                raise ValueError(f"negative control not sensitive: {name}")
        elif max_scaled > tol * (1.0 + 1.0e-6):
            raise ValueError(f"unexpected numerical mismatch: {name}")
        records[name] = dict(count=int(count_field), max_abs=max_abs,
                             max_scaled=max_scaled, max_reference=max_reference,
                             max_actual=max_actual, tolerance=tol, floor=floor)
    if set(records) != required_cases():
        raise ValueError(f"missing={sorted(required_cases()-set(records))}; "
                         f"extra={sorted(set(records)-required_cases())}")
    for prefix in ("planck_", "solar_", "aba_"):
        counts = {record["count"] for name, record in records.items() if name.startswith(prefix)}
        if len(counts) != 1:
            raise ValueError(f"inconsistent active counts for {prefix}: {counts}")
    return records


def self_test():
    cases = sorted(required_cases())
    def row(name, value="0.0"):
        scaled = "0.01" if name in ("aba_stale_b", "aba_stale_a") else value
        return f"TABLE_METRIC,{name},32,4,0,{scaled},1,1,{2.0**-18:.17e},1e-8"
    sample = "\n".join([*(row(name) for name in cases), "TABLE_ABA_EXACT_CONTROLS_PASSED"])
    validate(sample, "sp")
    for bad in (sample + "\n" + row(cases[0]), "\n".join(row(n) for n in cases[1:]),
                sample.replace(row("aba_b"), row("aba_b", "nan")),
                sample.replace(row("aba_stale_b"), row("aba_stale_b").replace("0.01", "0.0")),
                sample.replace("TABLE_ABA_EXACT_CONTROLS_PASSED", "")):
        try:
            validate(bad, "sp")
        except ValueError:
            continue
        raise AssertionError("invalid metrics were accepted")
    print("metrics validator controls passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("precision", nargs="?", choices=("sp", "dp"))
    parser.add_argument("log", nargs="?", type=Path)
    args = parser.parse_args()
    if args.self_test:
        if args.precision or args.log:
            parser.error("--self-test takes no positional arguments")
        self_test()
        return
    if not args.precision or not args.log:
        parser.error("precision and log are required")
    print(json.dumps(validate(args.log.read_text(), args.precision), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
