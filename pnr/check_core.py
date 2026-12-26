#!/usr/bin/env python3
"""Bind a physical checkpoint to the recorded elaboration and mapping checks."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import check_layout
import compare
import reset_tree
import timing_inputs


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


def bind_routed(mapping, netlist, report):
    record = json.loads(report.read_text())
    expected = {name: digest(mapping / name)
                for name in ("tt.lib", "elaborated.json", "qed_top.nl.v")}
    expected["routed"] = digest(netlist)
    compare.check(record["sha256"] == expected, "routed comparison input mismatch")
    compare.check(record["result"] == "equivalent" and
                  record["control"] == "clock on data input rejected" and
                  (record["flops"], record["rings"], record["free_undefined_bits"])
                  == (11698, 8, 23228), "incomplete routed comparison")


def audit(mapping, final, evidence, cec=None):
    bind(mapping, evidence)
    netlist = final / "nl" / "qed_top.nl.v"
    bind_routed(mapping, netlist, cec or evidence / (final.parent.name + "_cec.json"))
    layout = check_layout.check(final, False)
    connectivity = compare.audit(mapping / "qed_top.nl.v", netlist)
    resets = reset_tree.audit(netlist)
    compare.check(layout["sha256"][netlist.name] == connectivity["physical_sha256"]
                  == resets["physical_sha256"], "different layout inputs")
    timing = timing_inputs.audit(final.parent, netlist)
    for rc, expected in timing["spef_sha256"].items():
        compare.check(digest(final / "spef" / rc / f"qed_top.{rc}.spef") == expected,
                      f"final SPEF mismatch at {rc}")
    return dict(layout=layout, connectivity=connectivity, reset=resets, timing_inputs=timing)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapping", type=Path)
    parser.add_argument("final", type=Path)
    parser.add_argument("--cec", type=Path, help="direct routed comparison JSON for a new run")
    args = parser.parse_args()
    evidence = Path(__file__).resolve().parents[1] / "evidence" / "audit"
    print(json.dumps(audit(args.mapping, args.final, evidence, args.cec), indent=2))
