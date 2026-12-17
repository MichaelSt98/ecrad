#!/usr/bin/env python3
"""Check the complete A-B-A snapshot against the frozen donor fixture."""
import argparse
import hashlib
import math
import struct

HASHES = {
    "sp": "f338d615145d29be4c8f4f015d02c8c2d632a0ec894c246e64343a3293726a36",
    "dp": "e63a52454b9c3de9e5ef7aad394e55b5045b4f13c8a1c0a8a0008cb7fc1bd3ca",
}
COUNT = 3 * 4 * 7 * 3 * 10 * 67


def check(reference, candidate, precision):
    fmt = "f" if precision == "sp" else "d"
    size = struct.calcsize(fmt)
    if len(reference) != COUNT * size or len(candidate) != len(reference):
        raise ValueError("snapshot size mismatch")
    for data in (reference, candidate):
        if not all(math.isfinite(x[0]) for x in struct.iter_unpack("=" + fmt, data)):
            raise ValueError("nonfinite snapshot")
    if candidate != reference:
        raise ValueError("donor mismatch")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--precision", choices=HASHES, required=True)
    parser.add_argument("--reference", required=True)
    parser.add_argument("--candidate", required=True)
    args = parser.parse_args()
    reference = open(args.reference, "rb").read()
    candidate = open(args.candidate, "rb").read()
    if hashlib.sha256(reference).hexdigest() != HASHES[args.precision]:
        raise ValueError("frozen donor hash mismatch")
    check(reference, candidate, args.precision)
    for corrupt in (candidate[:-1], bytes([candidate[0] ^ 1]) + candidate[1:],
                    struct.pack("=f" if args.precision == "sp" else "=d", float("nan"))
                    + candidate[4 if args.precision == "sp" else 8:]):
        try:
            check(reference, corrupt, args.precision)
        except ValueError:
            pass
        else:
            raise ValueError("corruption control accepted")
    print("PASS frozen donor exact snapshot and size/bit/NaN controls")


if __name__ == "__main__":
    main()
