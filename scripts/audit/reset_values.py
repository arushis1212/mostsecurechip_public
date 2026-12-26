#!/usr/bin/env python3
"""Verify asynchronous reset wiring and stored values on the mapped QED_RO."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

from netlist import AuditError, graph, require


def check(top, state, inverted):
    nets = top["netnames"]
    external, = nets["rst_n"]["bits"]
    clock, = nets["clk"]["bits"]
    seen = set()

    def bits(name, width, root, value=0):
        source = nets[name]["bits"]
        require(len(source) == width, f"wrong width for {name}")
        for i, bit in enumerate(source):
            require(bit not in seen, f"alias {name}[{i}]")
            seen.add(bit)
            expected = (root, (value >> i) & 1, clock)
            require(state[bit] == expected, f"reset mismatch {name}[{i}]")
        return source

    for domain in "abs":
        root, = nets["r" + domain]["bits"]
        chain = bits(f"u_r{domain}.r", 2, external)
        require(chain[1] == root, "wrong reset root")
        if domain == "s":
            bits("u_spi.rx_pl", 512, root)
            bits("u_spi.tx", 528, root, 0xf00f << 512)
            for crc in ("rx", "tx"):
                bits("u_spi.crc_" + crc, 32, root, 0xffffffff)
            continue
        dp = "u_" + domain + ".u_dp."
        base = dp + "u_ascon."
        for reg in ("ka0", "ka1", "ks0", "ks1", "w0", "w1", "pcr", "o0", "o1", "s0", "s1"):
            width = dict(o=64, s=320).get(reg[0], 256)
            name = (base if width == 320 else dp) + "u_sec_" + reg
            value = (1 << width) - 1 if domain == "b" else 0
            stored = bits(name + ".r", width, root, value)
            visible = nets[name + ".q"]["bits"]
            if value:
                require([inverted.get(b) for b in visible] == stored, f"bad inversion {name}")
            else:
                require(visible == stored, f"bad direct connection {name}")
        bits(base + "zbuf", 320, root)
        for i in range(320):
            for reg in ("i0", "i1", "c0", "c1"):
                bits(base + f"g_w[{i//64}].g_b[{i%64}].u_sec_and." + reg, 1, root)
    require(len(seen) == 9430, f"unexpected inventory {len(seen)}")
    return len(seen)


def audit(folder):
    data = (folder / "topflat.json").read_bytes()
    modules = json.loads(data)["modules"]
    _, flops, _ = graph(modules)
    top = modules["qed_top"]
    state, inverted = {}, {}
    for cell in top["cells"].values():
        kind, pins = cell["type"], cell["connections"]
        if kind in ("sky130_fd_sc_hd__dfrtp_1", "sky130_fd_sc_hd__dfstp_1"):
            value = int("SET_B" in pins)
            root, = pins["SET_B" if value else "RESET_B"]
            state[pins["Q"][0]] = (root, value, pins["CLK"][0])
        if kind.startswith(("sky130_fd_sc_hd__inv_", "sky130_fd_sc_hd__clkinv_")):
            inverted[pins["Y"][0]] = pins["A"][0]
    require(state.keys() == flops and len(flops) == 11698, "wrong flop inventory")
    checked = check(top, state, inverted)
    q = top["netnames"]["u_b.u_dp.u_sec_ka0.r"]["bits"][0]
    root, value, clock = state[q]
    for bad in ((root, 0, clock), (top["netnames"]["ra"]["bits"][0], value, clock)):
        try:
            check(top, {**state, q: bad}, inverted)
        except AuditError as exc:
            require("reset mismatch u_b.u_dp.u_sec_ka0.r[0]" in str(exc), "unrelated rejection")
        else:
            raise AuditError("bad reset accepted")
    return dict(scope="mapped reset topology and values only, no electrical guarantee",
                checked=checked, synchronizers=6, datapath=7680, mask_buffers=640,
                spi_payload_and_crc=1104, controls=["wrong stored polarity", "wrong reset source"],
                topflat_sha256=sha256(data).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapping", type=Path)
    print(json.dumps(audit(parser.parse_args().mapping), indent=2))
