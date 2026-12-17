#!/usr/bin/env python3
"""Run the private table test with trace and independent fixture controls."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

sys.dont_write_bytecode = True
from private_ecckd_tables_metrics import validate


def fixture_ng(ncdump, path):
    header = subprocess.run([ncdump, '-h', str(path)], check=True, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, universal_newlines=True).stdout
    found = re.findall(r'^\s*g_point\s*=\s*(\d+)\s*;', header, re.MULTILINE)
    if len(found) != 1 or int(found[0]) <= 0:
        raise ValueError(f'cannot determine g_point dimension in {path}')
    return int(found[0])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('device', 'host-negative'))
    parser.add_argument('precision', choices=('sp', 'dp'))
    parser.add_argument('executable')
    parser.add_argument('lw', type=Path)
    parser.add_argument('sw', type=Path)
    parser.add_argument('ncdump')
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    env = os.environ.copy()
    env['ACC_DEVICE_TYPE'] = 'host' if args.mode == 'host-negative' else 'nvidia'
    env['NVCOMPILER_ACC_NOTIFY'] = '1'
    run = subprocess.run([args.executable, str(args.lw), str(args.sw)], env=env,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         universal_newlines=True, timeout=120)
    text = run.stdout + run.stderr
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(text)
    try:
        if args.mode == 'host-negative':
            if run.returncode == 0 or 'device execution required' not in text or 'launch CUDA kernel' in text:
                raise ValueError('forced-host rejection or no-launch control failed')
        else:
            if run.returncode != 0:
                raise ValueError(f'device test exited {run.returncode}')
            lw_ng, sw_ng = fixture_ng(args.ncdump, args.lw), fixture_ng(args.ncdump, args.sw)
            records = validate(text, args.precision, lw_ng, sw_ng)
            args.output.with_suffix('.json').write_text(json.dumps(records, indent=2, sort_keys=True) + '\n')
    except (ValueError, KeyError) as exc:
        print(f'{exc}\n--- captured output ---\n{text}', file=sys.stderr)
        return 1
    print(f'{args.mode} {args.precision} controls passed; log: {args.output}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
