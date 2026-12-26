#!/usr/bin/env python3
"""Check all QED_RO reset roots and clock sources in scalar unpowered Verilog."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

from compare import parse, check


def verify(gates):
    direct, reset_loads = {}, Counter()
    for name, (kind, pins) in gates.items():
        if kind not in ("dfrtp", "dfstp"):
            continue
        check(pins["CLK"] == ("input", "clk"), f"non-buffered clock logic on {name}")
        pin = "RESET_B" if kind == "dfrtp" else "SET_B"
        check(set(pins) == {"CLK", "D", pin}, f"wrong pins on {name}")
        if pins[pin] == ("input", "rst_n"):
            check(kind == "dfrtp", "synchronizer must clear on reset")
            direct[("gate", name, "Q")] = pins["D"]
        else:
            reset_loads[pins[pin]] += 1
    first = {q for q, d in direct.items() if d == ("constant", "HI")}
    second = {q: d for q, d in direct.items() if d in first}
    check(len(direct) == 6 and len(first) == len(second) == 3, "wrong synchronizer lengths")
    check(set(second.values()) == first, "merged first stages")
    check(second.keys() == reset_loads.keys(), "unexpected reset sources")
    check(sorted(reset_loads.values()) == [3150, 4271, 4271], "wrong reset domain counts")
    return sorted(reset_loads.values())


def audit(path):
    text = path.read_text()
    _, _, gates = parse(text)
    domains = verify(gates)
    name = next(n for n, (k, p) in gates.items()
                if k == "dfrtp" and p["RESET_B"][0] == "gate")
    kind, pins = gates[name]
    for pin in ["CLK", "RESET_B"]:
        bad = {**pins, pin: ("constant", "HI")}
        try:
            verify({**gates, name: (kind, bad)})
        except ValueError:
            continue
        raise ValueError(f"failed to detect tied {pin}")
    return dict(synchronized_reset_loads=domains, synchronizer_pairs=3,
                clock_loads=sum(domains) + 6, negative_controls=["tied clock", "tied reset"],
                physical_sha256=sha256(text.encode()).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("netlist", type=Path)
    print(json.dumps(audit(parser.parse_args().netlist), indent=2))
