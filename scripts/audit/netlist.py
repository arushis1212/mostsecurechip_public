#!/usr/bin/env python3
"""Structural checks on the sky130 HD views produced by scripts/synth.sh."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import re

# Accept only the combinational families and asynchronous flops used by this flow.
COMB = re.compile(r"(?:[ao][0-9b]+[ao]i?|n?(?:and|or)\d+b*|x?nor2|xor2|mux2i?|"
                  r"maj3|(?:clk)?inv|buf|lpflow_(?:isobufsrc|inputiso1p))")
SEC = re.compile(r"\.u_sec_\w+\.r$|\.u_sec_and\.[ic][01]$")


class AuditError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise AuditError(message)


def inventory(module):
    return {n: len(v["bits"]) for n, v in module["netnames"].items() if SEC.search(n)}


def graph(modules):
    """Include all inputs, even clocks, resets and sequential feedback."""
    top = modules["qed_top"]
    drivers, flops, owned = {}, set(), defaultdict(set)
    inputs = {b for port in top["ports"].values() if port["direction"] == "input"
              for b in port["bits"]}
    for name, cell in top["cells"].items():
        kind = cell["type"]
        pins = cell["connections"]
        if kind == "$scopeinfo" and not pins:
            continue
        match = re.fullmatch(r"sky130_fd_sc_hd__(\w+)_\d+", kind)
        require(match and kind in modules, f"unrecognized cell {kind}")
        family = match[1]
        ff = family in ("dfrtp", "dfstp")
        require(ff or COMB.fullmatch(family), f"unsupported or scan cell {kind}")
        directions = {p: v["direction"] for p, v in modules[kind]["ports"].items()}
        require(directions == cell["port_directions"] and pins.keys() == directions.keys(),
                f"invalid pin list {name}")
        ins, outs = set(), []
        for pin, bits in pins.items():
            require(len(bits) == 1, f"non-scalar pin {name}.{pin}")
            bit = bits[0]
            if directions[pin] == "input":
                if bit not in ("0", "1"):
                    require(isinstance(bit, int), f"unknown input {name}.{pin}")
                    ins.add(bit)
            else:
                require(directions[pin] == "output" and isinstance(bit, int), f"bad output {name}")
                outs.append(bit)
        require(len(outs) == 1 and outs[0] not in drivers and outs[0] not in inputs,
                f"bad or duplicate driver {name}")
        bit = outs[0]
        drivers[bit] = ins
        owned[name.split(".", 1)[0].removeprefix("$flatten\\")].add(bit)
        if ff:
            flops.add(bit)
    used = set().union(*drivers.values())
    require(used <= drivers.keys() | inputs, "undriven cell input")
    return drivers, flops, owned


def fanin(drivers, roots, cut=()):
    seen, todo = set(), list(roots)
    while todo:
        bit = todo.pop()
        if bit not in seen and bit not in cut:
            seen.add(bit)
            todo.extend(drivers.get(bit, ()))
    return seen


def check(top, expected, drivers, flops, owned):
    def net(name, width):
        bits = top["netnames"].get(name, {}).get("bits", [])
        require(len(bits) == len(set(bits)) == width and all(isinstance(b, int) for b in bits),
                f"missing, shorted or constant net {name}")
        return set(bits)

    require(inventory(top) == expected and len(expected) == 2601 and sum(expected.values()) == 7907,
            "T13 security register inventory changed")
    registers = set()
    control, data = set(), set()
    for name, width in expected.items():
        bits = net(name, width)
        require(bits <= flops and not bits & registers, f"T13 missing or merged flop {name}")
        registers.update(bits)
        if ".u_ctl." in name:
            control.update(bits)
        if ".u_dp." in name:
            data.update(bits)
    payload = net("u_spi.rx_pl", 512)
    require(payload <= flops and payload == net("pl", 512), "invalid payload source")
    secret = data | payload
    alarms = set()
    # Both controller alarms and the shared SPI alarm now participate in
    # clearing. Only the three specific merger flop outputs may be cut.
    for c in "abs":
        alarm = net("al_" + c, 1)
        require(alarm == net(f"u_m.u_sec_alarm_{c}.r", 1), "invalid alarm cut")
        alarms.update(alarm)
    require(len(control) == 222 and len(alarms) == 3 and len(data) == 7680,
            "invalid data, control or alarm endpoints")
    require(net("u_spi.alarm_i", 1) == net("al_s", 1), "wrong SPI alarm source")
    for c in "ab":
        require(net(f"u_{c}.alarm_i", 1) == net("al_" + c, 1), "wrong controller alarm source")
    require(not fanin(drivers, control, alarms) & secret, "T1 data reaches control")
    rng = owned["u_rng"]
    require(rng and net("z", 160) <= rng, "missing RNG")
    require(not fanin(drivers, rng) & secret, "T9 data reaches RNG")

    lanes = set()
    for c in "ab":
        name = f"u_{c}.u_dp.u_sec_declass."
        lane = net(c + "l", 64)
        require(lane == net(name + "y", 64), "invalid declassification cut")
        for i, pin in enumerate("ab"):
            output = f"u_{c}.u_dp.u_sec_o{i}.q"
            require(net(name + pin, 64) == net(output, 64) and
                    top["netnames"][name + pin]["bits"] == top["netnames"][output]["bits"],
                    "unexpected release source")
        for y, a, b in zip(*(top["netnames"][name + p]["bits"] for p in "yab")):
            require(drivers[y] == {a, b}, "unexpected release inputs")
        lanes.update(lane)
    pins = {b for port in top["ports"].values() if port["direction"] == "output"
            for b in port["bits"]}
    require(len(pins) == 6 and pins <= drivers.keys() and len(lanes) == 128, "invalid pins or lanes")
    require(not fanin(drivers, pins, lanes) & secret, "T4 unreleased data reaches pin")
    uncut = fanin(drivers, pins)
    require(lanes <= uncut and data <= uncut, "release paths missing")

    # Require exactly the specified incoming wires for each copy. Also traverse
    # upstream through shared logic, stopping at alarm and payload-clear feedback.
    shared = net("clk", 1) | net("op", 16) | net("fok", 1) | payload | net("raw", 128)
    cuts = alarms | net("ac", 1) | net("bc", 1)
    for c, other, suffix in (("a", "b", ""), ("b", "a", "_b")):
        local = owned["u_" + c]
        allowed = shared | net("r" + c, 1) | net("al_" + c, 1) | net("z" + suffix, 160)
        for signal in ("go", "rok", "rf"):
            allowed |= net(signal + suffix, 1)
        external = set().union(*(drivers[b] for b in local)) - local
        require(external == allowed and len(external) == 823, f"T6 unexpected copy {c} input")
        require(not fanin(drivers, local, cuts) & owned["u_" + other], f"T6 crossing into copy {c}")
    return dict(mapped_cells=len(drivers), flops=len(flops), security_flops=len(registers),
                data_flops=len(data), control_flops=len(control), payload_flops=len(payload),
                rng_cells=len(rng), output_pins=len(pins), release_bits=len(lanes),
                uncut_data_flops=len(uncut & data), copy_cells=[len(owned["u_" + c]) for c in "ab"])


def negative_controls(top, expected, drivers, flops, owned):
    # Perturb one edge or register binding at a time. Require the intended failure.
    def bit(name):
        return top["netnames"][name]["bits"][0]

    key = bit("u_a.u_dp.u_sec_ka0.r")
    tests = [
        ("T1", bit("u_a.u_ctl.u_sec_ac.r"), bit("u_spi.rx_pl")),
        ("T4", bit("spi_miso_o"), key),
        ("T9", bit("raw"), bit("u_spi.rx_pl")),
        ("T6", bit("u_b.u_dp.u_sec_ka0.r"), key),
    ]
    caught = []
    for tag, sink, source in tests:
        altered = dict(drivers)
        altered[sink] = drivers[sink] | {source}
        try:
            check(top, expected, altered, flops, owned)
        except AuditError as error:
            require(str(error).startswith(tag + " "), f"{tag} failed for wrong reason: {error}")
            caught.append(tag)
        else:
            raise AuditError(f"missed negative control {tag}")
    alias = top["netnames"]["u_m.u_sec_alarm_a.r"]["bits"]
    original = alias[0]
    try:
        alias[0] = bit("u_m.u_sec_alarm_b.r")
        check(top, expected, drivers, flops, owned)
    except AuditError as error:
        require(str(error).startswith("T13"), str(error))
        caught.append("T13")
    else:
        raise AuditError("missed merged alarm registers")
    finally:
        alias[0] = original
    return caught


def source_view(top, physical):
    """Reject substitution of the deterministic LFSR for the physical source."""
    src = "u_rng.u_src."
    nets = top["netnames"]
    cells = top["cells"]
    lengths = (11, 13, 17, 19, 23, 29, 31, 37)
    if not physical:
        require(src + "ring" not in nets and len(nets[src + "l"]["bits"]) == 31,
                "expected the LFSR model")
        return "LFSR"
    require(src + "l" not in nets, "deterministic model in physical design")
    outputs = nets[src + "ring"]["bits"]
    require(len(outputs) == 8, "wrong number of rings")
    seen = set()
    for i, size in enumerate(lengths):
        base = src + f"g_ring[{i}]."
        prefix = base + "u_ro."
        nodes = nets[prefix + "node"]["bits"]
        require(len(nodes) == len(set(nodes)) == size and not seen.intersection(nodes),
                f"ring {i} missing or shorted")
        seen.update(nodes)
        nand = cells[prefix + "u_nand"]
        require(nand["type"] == "sky130_fd_sc_hd__nand2_1" and
                nand["connections"] == dict(A=nets["rs"]["bits"], B=[nodes[-1]], Y=[nodes[0]]),
                f"ring {i} feedback")
        for j in range(1, size):
            inv = cells[prefix + f"g_inv[{j}].u_inv"]
            require(inv["type"] == "sky130_fd_sc_hd__inv_2" and
                    inv["connections"] == dict(A=[nodes[j-1]], Y=[nodes[j]]),
                    f"ring {i} inverter {j}")
        require(outputs[i] == nodes[-1] and nets[base + "u_sync.d"]["bits"] == [nodes[-1]],
                f"ring {i} not connected to sampler")
    return "QED_RO (8 rings, topology only)"


def audit(folder, physical=False):

    def digest(name):
        return sha256((folder / name).read_bytes()).hexdigest()

    expected = inventory(json.loads((folder / "elaborated.json").read_bytes())["modules"]["qed_top"])
    modules = json.loads((folder / "topflat.json").read_bytes())["modules"]
    view = source_view(modules["qed_top"], physical)
    args = (modules["qed_top"], expected, *graph(modules))
    counts = check(*args)
    caught = negative_controls(*args)
    return dict(view=f"pre-layout sky130_fd_sc_hd, {view}, SAMPLE_DIV=64",
                yosys=(folder / "version.txt").read_text().split(" (git")[0].strip(),
                sha256={f: digest(f) for f in ("elaborated.json", "topflat.json", "tt.lib")},
                counts=counts, passed=["T1", "T4", "T6 structural", "T9", "T13"],
                negative_controls_caught=caught)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=Path("build/synth"))
    parser.add_argument("--ro", action="store_true", help="require eight ring oscillators")
    args = parser.parse_args()
    print(json.dumps(audit(args.folder, args.ro), indent=2))
