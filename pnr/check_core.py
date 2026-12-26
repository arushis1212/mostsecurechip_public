#!/usr/bin/env python3
"""Bind a physical checkpoint to the recorded elaboration and mapping checks."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import check_layout
import compare
import reset_tree


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def bind(mapping, evidence):
    def read(name):
        return json.loads((evidence / (name + ".json")).read_text())

    for name in ("sky130_ro", "mapping", "elaboration"):
        record = read(name)
        if name != "sky130_ro":
            compare.check(record["result"] == "equivalent", f"{name} comparison failed")
        files = {"tt.lib", "elaborated.json", "topflat.json"}
        if name == "mapping":
            files = {"tt.lib", "generic.json", "topflat.json", "qed_top.nl.v"}
        elif name == "elaboration":
            files = {"tt.lib", "elaborated.json", "qed_top.nl.v"}
        compare.check(record["sha256"].keys() == files, f"wrong inputs in {name}")
        for path in files:
            compare.check(digest(mapping / path) == record["sha256"][path],
                          f"{name} input mismatch for {path}")


def audit(mapping, final, evidence):
    bind(mapping, evidence)
    layout = check_layout.check(final, False)
    netlist = final / "nl" / "qed_top.nl.v"
    connectivity = compare.audit(mapping / "qed_top.nl.v", netlist)
    resets = reset_tree.audit(netlist)
    compare.check(layout["sha256"][netlist.name] == connectivity["physical_sha256"]
                  == resets["physical_sha256"], "different layout inputs")
    return dict(layout=layout, connectivity=connectivity, reset=resets)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapping", type=Path)
    parser.add_argument("final", type=Path)
    args = parser.parse_args()
    evidence = Path(__file__).resolve().parents[1] / "evidence" / "audit"
    print(json.dumps(audit(args.mapping, args.final, evidence), indent=2))
