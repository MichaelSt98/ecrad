#!/usr/bin/env python3
"""Run Planck negative controls, retaining raw outputs and process statuses.

Use a new log directory per executable.  The missed-refresh mode skips the B
perturbation; it checks sensitivity of the oracle, not a real cache defect.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("log_dir", type=Path)
    args = parser.parse_args()
    program = args.program.resolve(strict=True)
    args.log_dir.mkdir(parents=True, exist_ok=False)
    patterns = {
        "normal": None,
        "corrupt_expected": r"A1:\s*mismatch at\s+1\s+5\b",
        "miss_refresh": r"B:\s*mismatch at\s+1\s+1\b",
    }
    statuses = {}
    success = True
    for mode, pattern in patterns.items():
        command = [str(program)] + ([] if mode == "normal" else [mode])
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        (args.log_dir / (mode + ".stdout")).write_bytes(result.stdout)
        (args.log_dir / (mode + ".stderr")).write_bytes(result.stderr)
        text = result.stdout.decode("utf-8", errors="replace")
        if pattern is None:
            valid = result.returncode == 0 and "ecckd_planck: PASS" in text and "mismatch" not in text
        else:
            valid = result.returncode > 0 and re.search(pattern, text) is not None and "ecckd_planck: PASS" not in text
        statuses[mode] = {"command": command, "returncode": result.returncode, "diagnostic_valid": valid}
        success = success and valid
        print(mode, "raw exit", result.returncode, "diagnostic valid", valid)
    (args.log_dir / "statuses.json").write_text(json.dumps(statuses, indent=2) + "\n")
    return 0 if success else 1


if __name__ == "__main__":
    sys.exit(main())
