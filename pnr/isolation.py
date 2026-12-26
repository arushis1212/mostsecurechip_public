#!/usr/bin/env python3
"""Carry the audited security graph through serialization and routing."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import sys

import compare
from compare import check

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts" / "audit"))
import netlist


def bridge(top, serialized):
    """Match all drivers from outputs backward, including sequential feedback."""
    inputs, outputs, gates = serialized
    sources = {"0": ("constant", "LO"), "1": ("constant", "HI")}
    logic, todo = {}, []
    ports = top["ports"]
    for direction, names in (("input", inputs), ("output", outputs)):
        check(set(names) == {n for n, p in ports.items() if p["direction"] == direction},
              "different top ports")
    for name, port in ports.items():
        bit, = port["bits"]
        if port["direction"] == "input":
            sources[bit] = ("input", name)
        else:
            todo.append((bit, outputs[name]))

    # The mapped audit has already checked the pin directions, drivers,
    # allowed cell families and register inventory on this exact JSON.
    for name, cell in top["cells"].items():
        if cell["type"] == "$scopeinfo":
            continue
        family = re.fullmatch(r"sky130_fd_sc_hd__(\w+)_\d+", cell["type"])[1]
        pins = {k: b for k, (b,) in cell["connections"].items()}
        pin, = set(pins) & {"X", "Y", "Q"}
        bit = pins.pop(pin)
        check(bit not in sources, "duplicate mapped driver")
        if family == "buf":
            check(set(pins) == {"A"} and pin == "X", "unexpected buffer pins")
            sources[bit] = ("buffer", pins["A"])
        else:
            sources[bit] = ("gate", name, pin)
            logic[name] = ("inv" if family == "clkinv" else family), pins

    # Names such as $flatten and $abc are lost during serialization. The
    # port and pin labels provide a deterministic traversal even around
    # feedback loops. Each nonbuffer instance must have a unique partner.
    matched, used = {}, set()
    while todo:
        bit, right = todo.pop()
        left = sources[bit]
        chain = set()
        while left[0] == "buffer":
            check(bit not in chain, "buffer loop")
            chain.add(bit)
            bit = left[1]
            left = sources[bit]
        if left[0] != "gate":
            check(left == right, "changed constant or primary input")
            continue
        check(right[0] == "gate" and left[2] == right[2], "driver type changed")
        name, target = left[1], right[1]
        if name in matched:
            check(matched[name] == target, "driver split")
            continue
        check(target not in used, "drivers merged")
        matched[name] = target
        used.add(target)
        kind, pins = logic[name]
        other, links = gates[target]
        check(kind == other and pins.keys() == links.keys(), f"cell type or pins changed at {target}")
        todo.extend((bit, links[pin]) for pin, bit in pins.items())
    check(matched.keys() == logic.keys() and used == gates.keys(), "incomplete traversal")
    return len(matched)


def audit(mapping, physical):
    reference = json.loads((ROOT / "evidence/audit/sky130_ro.json").read_bytes())
    record = netlist.audit(mapping, True)
    check(record == reference, "mapped isolation audit differs from recorded run")
    raw = (mapping / "topflat.json").read_bytes()
    check(sha256(raw).hexdigest() == record["sha256"]["topflat.json"], "mapping changed")
    top = json.loads(raw)["modules"]["qed_top"]
    mapped = mapping / "qed_top.nl.v"
    data = mapped.read_bytes()
    count = bridge(top, compare.parse(data.decode(), canonical=False))
    result = compare.audit(mapped, physical)
    check(sha256(data).hexdigest() == result["mapped_sha256"] and
          count == result["logic_and_storage"] == 68530, "different physical input")
    return dict(scope="digital fan-in modulo transparent buffers, sizing and symmetric pins",
                passed=record["passed"], counts=record["counts"],
                mapped_controls=record["negative_controls_caught"],
                mapped_hashes=record["sha256"], matched_nonbuffer_cells=count,
                routed=result)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapping", type=Path)
    parser.add_argument("physical", type=Path)
    args = parser.parse_args()
    print(json.dumps(audit(args.mapping, args.physical), indent=2))
