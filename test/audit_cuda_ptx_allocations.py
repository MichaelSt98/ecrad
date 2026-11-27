#!/usr/bin/env python3
"""Find potential device-heap calls and fixed local storage in retained PTX."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import re


HEADER = re.compile(r"(?:\.visible\s+)?\.(entry|func)\s+(?:\([^)]*\)\s*)?([\w.$]+)\s*\(")
CALL = re.compile(r"\bcall(?:\.uni)?\s+(?:\([^)]*\)\s*,\s*)?([\w.$]+)\s*,")
HEAP = re.compile(r"(?:^|_)(?:malloc|calloc|realloc|free)(?:$|_)|(?:pgi|pgf90).*alloc", re.I)


def parse_ptx(text, filename):
    text = re.sub(r"//[^\n]*", "", text)
    result = []
    for match in HEADER.finditer(text):
        params_end = text.find(")", match.end())
        start, semicolon = text.find("{", params_end), text.find(";", params_end)
        if start < 0 or 0 <= semicolon < start:
            continue  # External declaration, not a function body.
        depth, end = 1, start+1
        while end < len(text) and depth:
            depth += (text[end] == "{") - (text[end] == "}")
            end += 1
        if depth:
            raise ValueError(f"{filename}: unbalanced PTX body")
        body = text[start:end]
        result.append({
            "file": filename, "name": match[2], "kind": match[1],
            "calls": sorted(set(CALL.findall(body))),
            "ptx_local_depot_bytes": sum(map(int, re.findall(r"__local_depot\w*\[(\d+)\]", body))),
        })
    return result


def audit(paths):
    functions = [row for path in paths for row in parse_ptx(path.read_text(), str(path))]
    by_name = defaultdict(list)
    for row in functions:
        by_name[row["name"]].append(row)
    for root in functions:
        seen, pending, heap, unresolved = set(), [root], set(), set()
        while pending:
            row = pending.pop()
            key = row["file"], row["name"]
            if key in seen:
                continue
            seen.add(key)
            for call in row["calls"]:
                if HEAP.search(call):
                    heap.add(call)
                elif call in by_name:
                    local = [r for r in by_name[call] if r["file"] == row["file"]]
                    pending.extend(local or by_name[call])
                else:
                    unresolved.add(call)
        root["potential_reachable_heap_calls"] = sorted(heap)
        root["unresolved_external_calls"] = sorted(unresolved)
    return {
        "functions": functions,
        "notes": [
            "Static potential-call audit, not proof that a runtime branch executes.",
            "Host cuMemAlloc/CUDA API traces do not expose device-side malloc calls.",
            "Fixed PTX local storage is not device-heap allocation; consult ptxas/NCU for actual spills/stack.",
            "Unresolved external/indirect calls need separate inspection; absence here is not a universal no-allocation proof.",
        ],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.write_text(json.dumps(audit(sorted(args.directory.glob("*.ptx"))), indent=2))
