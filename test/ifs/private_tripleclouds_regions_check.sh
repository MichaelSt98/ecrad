#!/usr/bin/env bash
# (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "Usage: $0 EXECUTABLE CONTROL" >&2
    exit 2
fi
exe=$1
mode=$2
case "$mode" in
    pass) expected='' ;;
    stale-region) expected='A-B-A region mismatch' ;;
    stale-mask) expected='A-B-A mask mismatch' ;;
    region-padding) expected='A-B-A region padding overwritten' ;;
    scale-padding) expected='A-B-A region padding overwritten' ;;
    mask-padding) expected='A-B-A mask padding overwritten' ;;
    top-padding) expected='A-B-A mask padding overwritten' ;;
    nonfinite) expected='A-B-A nonfinite values' ;;
    *) echo "Unknown control: $mode" >&2; exit 2 ;;
esac
log=$(mktemp ./regions-check.XXXXXXXX)
trap 'rm -f -- "$log"' EXIT
status=0
NVCOMPILER_ACC_NOTIFY=1 "$exe" "$mode" > "$log" 2>&1 || status=$?
cat "$log"
# An intended failure must still run both actual device kernels.
grep -q 'launch CUDA kernel.*function=calc_tripleclouds_regions_acc' "$log"
grep -q 'launch CUDA kernel.*function=calc_tripleclouds_cloud_flags_acc' "$log"
if [[ $mode == pass ]]; then
    if [[ $status != 0 ]]; then echo "Unexpected failure ($status)" >&2; exit 1; fi
else
    if [[ $status == 0 ]]; then echo "Control unexpectedly passed: $mode" >&2; exit 1; fi
    grep -Fq "$expected" "$log"
    echo "PASS detected $mode"
fi
