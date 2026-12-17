#!/usr/bin/env python3
"""Compare a SW component snapshot to a saved present-interface capture.

The reference format is from the isolated present/absent interface test
30320713: host/device OD, host/device SSA, host/device solar. The current
snapshot contains only device OD, SSA and solar. This comparison is specific
to that real 32-g-point, 67-column, 9-level fixture.
"""
import argparse
from pathlib import Path

NG, NCOL, NLEV = 32, 67, 9


def reference_device(data, width):
    layer = NG * NCOL * NLEV * width
    solar = NG * NCOL * width
    if len(data) != 4 * layer + 2 * solar:
        raise ValueError('unexpected reference size')
    return data[layer:2*layer] + data[3*layer:4*layer] + data[4*layer+solar:]


def check(reference, candidate, width):
    expected = reference_device(reference, width)
    if len(candidate) != len(expected):
        raise ValueError('unexpected candidate size')
    if candidate != expected:
        raise ValueError('present SW outputs are not bit-identical to reference')


def self_test():
    for width in (4, 8):
        layer = NG * NCOL * NLEV * width
        solar = NG * NCOL * width
        reference = bytes(4 * layer + 2 * solar)
        expected = reference_device(reference, width)
        check(reference, expected, width)
        for offset in (0, layer, 2 * layer):
            altered = bytearray(expected)
            altered[offset] ^= 1
            try:
                check(reference, altered, width)
            except ValueError:
                pass
            else:
                raise AssertionError('snapshot corruption was accepted')
    print('SNAPSHOT_CONTROLS_PASSED')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--precision', choices=('sp', 'dp'))
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--candidate', type=Path)
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif args.precision and args.reference and args.candidate:
        check(args.reference.read_bytes(), args.candidate.read_bytes(), 4 if args.precision == 'sp' else 8)
        print('PRESENT_SNAPSHOT_BIT_IDENTICAL')
    else:
        parser.error('specify --self-test or precision, reference and candidate')
