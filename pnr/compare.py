#!/usr/bin/env python3
"""Compare scalar sky130 HD netlists before and after physical optimization."""
import argparse
from functools import lru_cache
from hashlib import sha256
import json
from pathlib import Path
import re

BUFFER = {"buf", "clkbuf", "clkdlybuf4s25", "clkdlybuf4s50", "dlygate4sd3",
          "clkdlybuf4s15", "clkdlybuf4s18", "dlymetal6s2s"}
EMPTY = {"tapvpwrvgnd", "decap", "fill"}
CELL = re.compile(r"sky130_fd_sc_hd__(\w+)_\d+\s+(\S+)\s+\((.*)\)", re.S)
PORT = re.compile(r"\.(\w+)\(\s*([^\s()]+)\s*\)")
SYMMETRIC = re.compile(r"(?:n?(?:and|or)[234]|x?nor2|xor2|maj3)")


def check(ok, detail):
    if not ok:
        raise ValueError(detail)


def parse(text, *, canonical=True):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S).strip()
    header, body = text.split(";", 1)
    match = re.fullmatch(r"module qed_top\s*\(([^()]+)\)", header)
    check(match and body.endswith("endmodule"), "wrong module")
    ports = [n.strip() for n in match[1].split(",")]
    sources, gates = {}, {}
    inputs, outputs, names = set(), set(), set()

    def drive(net, source):
        check(net not in sources, f"duplicate driver {net}")
        sources[net] = source

    for stmt in body[:-len("endmodule")].split(";"):
        stmt = stmt.strip()
        if not stmt or re.fullmatch(r"wire\s+\S+", stmt):
            continue
        if re.fullmatch(r"(?:input|output)\s+\w+", stmt):
            direction, net = stmt.split()
            if direction == "input":
                inputs.add(net)
                drive(net, ("input", net))
            else:
                outputs.add(net)
            continue
        m = CELL.fullmatch(stmt)
        check(m, f"unsupported statement {stmt[:100]}")
        kind, name, pins = m.groups()
        name = name.lstrip("\\")
        check(name not in names, f"duplicate cell {name}")
        names.add(name)
        if kind in EMPTY and not pins.strip():
            continue
        connected = {}
        for item in pins.split(","):
            match = PORT.fullmatch(item.strip())
            check(match, f"bad pin {item}")
            pin, net = match.groups()
            check(pin not in connected, f"duplicate pin {name}.{pin}")
            connected[pin] = net.lstrip("\\")
        if kind == "conb":
            check(set(connected) <= {"HI", "LO"}, "bad tie")
            for pin, net in connected.items():
                drive(net, ("constant", pin))
            continue
        if kind == "diode" and set(connected) == {"DIODE"}:
            continue
        if (kind in ("clkbuf", "inv", "clkinv") and set(connected) == {"A"}
                and re.fullmatch(r"clkload[0-9]+", name)):
            continue  # Clock tree load without an output.
        if kind in BUFFER:
            check(set(connected) == {"A", "X"}, f"buffer pins {name}")
            drive(connected["X"], ("buffer", connected["A"]))
            continue
        if kind == "clkinv":
            kind = "inv"
        check(set(connected) & {"X", "Y", "Q"}, f"missing output {kind} {name} {connected}")
        out, = set(connected) & {"X", "Y", "Q"}
        drive(connected.pop(out), ("gate", name, out))
        gates[name] = kind, connected
    check(len(ports) == len(set(ports)) and set(ports) == inputs | outputs
          and not inputs & outputs, "port mismatch")

    @lru_cache(None)
    def trace(net):
        check(net in sources, f"undriven {net}")
        source = sources[net]
        return trace(source[1]) if source[0] == "buffer" else source

    for net in sources:
        trace(net)
    signature = {}
    for name, (kind, pins) in gates.items():
        links = {pin: trace(net) for pin, net in pins.items()}
        if canonical and SYMMETRIC.fullmatch(kind):
            links = dict(zip(sorted(links), sorted(links.values())))
        if canonical and kind in ("a2111oi", "o2111ai"):
            # The Liberty functions are symmetric over B1,C1,D1 only
            # relative to the separate A1,A2 pair. Never mix the groups.
            pins3 = ("B1", "C1", "D1")
            links.update(zip(pins3, sorted(links[k] for k in pins3)))
        signature[name] = kind, links
    return sorted(inputs), {net: trace(net) for net in outputs}, signature


def compare(before, after):
    a, b, gold = before
    x, y, revised = after
    check(a == x and b == y, "top interface or output driver changed")
    delta = gold.keys() ^ revised.keys()
    check(not delta, f"{len(delta)} unmatched cells: {sorted(delta)[:5]}")
    changed = [k for k in gold if gold[k] != revised[k]]
    if changed:
        k = changed[0]
        raise ValueError(f"{len(changed)} changed cells, first {k}: {gold[k]} vs {revised[k]}")
    return dict(logic_and_storage=len(gold), outputs=len(b),
                flops=sum(k in ("dfstp", "dfrtp") for k, _ in gold.values()))


def audit(original, physical):
    before, after = (parse(p.read_text()) for p in (original, physical))
    summary = compare(before, after)
    check(summary["flops"] == 11698 and summary["outputs"] == 6, "wrong core view")
    flop = next(n for n, (k, _) in after[2].items() if k == "dfrtp")
    kind, pins = after[2][flop]
    for pin in ("D", "CLK", "RESET_B"):
        changed = {**pins, pin: ("constant", "HI" if pins[pin] != ("constant", "HI") else "LO")}
        altered = {**after[2], flop: (kind, changed)}
        try:
            compare(before, (*after[:2], altered))
        except ValueError:
            continue
        raise ValueError(f"missed {pin} substitution")
    return dict(**summary, controls=["D", "CLK", "RESET_B"],
                mapped_sha256=sha256(original.read_bytes()).hexdigest(),
                physical_sha256=sha256(physical.read_bytes()).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapped", type=Path)
    parser.add_argument("physical", type=Path)
    args = parser.parse_args()
    print(json.dumps(audit(args.mapped, args.physical), indent=2))
