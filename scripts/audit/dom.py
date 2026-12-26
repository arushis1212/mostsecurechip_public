#!/usr/bin/env python3
"""Mapped QED-1 checks for mask wiring, registered domains and diffusion."""
import argparse
from collections import defaultdict
from functools import lru_cache
import json
from pathlib import Path

from crc import rank
from netlist import AuditError, graph, require


def linear_rows(top, prefix):
    # Compute the transfer matrix from the actual mapped XOR/XNOR cells.
    # Round constants and inversions only affect the affine constant.
    nets = top["netnames"]
    inputs = nets[prefix + "t"]["bits"]
    outputs = nets[prefix + "y"]["bits"]
    require(len(set(inputs)) == len(outputs) == 320, "linear dimensions")
    matrix = {b: 1 << i for i, b in enumerate(inputs)}
    for b in nets[prefix + "rc"]["bits"]:
        require(b not in inputs, "round constant aliases state")
        matrix[b] = 0
    parents = {}
    for name, cell in top["cells"].items():
        if not name.replace("$flatten", "").replace("\\", "").startswith(prefix):
            continue
        kind = cell["type"]
        if kind == "$scopeinfo":
            continue
        require(kind.startswith(("sky130_fd_sc_hd__xor2_", "sky130_fd_sc_hd__xnor2_")),
                f"unsupported linear cell {kind}")
        pins = cell["connections"]
        out = next(pins[k][0] for k in ("X", "Y") if k in pins)
        parents[out] = (pins["A"][0], pins["B"][0])

    def row(bit):
        if bit not in matrix:
            a, b = parents[bit]
            matrix[bit] = row(a) ^ row(b)
        return matrix[bit]

    return [row(bit) for bit in outputs]


def check_rows(rows):
    require(rank(rows) == 320, "S4 rank")
    for i in range(320):
        a, b = (i + 64) % 320, (i + 128) % 320
        require(rank([rows[a], rows[b], rows[i], 1 << i]) == 4, f"S5 row {i}")


def check_masks(mask, connections):
    require(len(mask) == len(set(mask)) == 320, "mask buffer dimensions")
    require(connections == mask, "S2 mask wiring")


def check_domains(products, destinations, flop_loads):
    for source, (share, index) in products.items():
        targets = flop_loads[source] - {source}
        require(targets and targets <= destinations[share], f"S3 share {share}, bit {index}")


def must_fail(fn, *args):
    try:
        fn(*args)
    except AuditError:
        return
    raise AuditError(f"negative control accepted by {fn.__name__}")


def audit(folder):
    modules = json.loads((folder / "topflat.json").read_bytes())["modules"]
    top = modules["qed_top"]
    nets = top["netnames"]
    drivers, flops, _ = graph(modules)

    # Stop at the first downstream register, including outside either copy.
    consumers = defaultdict(set)
    for bit, sources in drivers.items():
        for source in sources:
            consumers[source].add(bit)

    @lru_cache(None)
    def sinks(bit):
        if bit in flops:
            return {bit}
        return set().union(*(sinks(x) for x in consumers[bit]))

    reference = None
    for copy in "ab":
        base = f"u_{copy}.u_dp.u_ascon."
        mask = nets[base + "zbuf"]["bits"]
        require(set(mask) <= flops, "unregistered mask buffer")
        products, loads, connections = {}, {}, []
        for i in range(320):
            g = base + f"g_w[{i//64}].g_b[{i%64}].u_sec_and."
            connections.extend(nets[g + "z"]["bits"])
            for share in (0, 1):
                source, = nets[g + f"c{share}"]["bits"]
                require(source in flops and source not in products, "merged product")
                products[source] = (share, i)
                loads[source] = set().union(*(sinks(x) for x in consumers[source]))
        check_masks(mask, connections)
        must_fail(check_masks, mask, [mask[1], *mask[1:]])
        states = [set(nets[base + f"u_sec_s{s}.r"]["bits"]) for s in (0, 1)]
        check_domains(products, states, loads)
        sample = next(iter(products))
        must_fail(check_domains, products, states,
                  {**loads, sample: loads[sample] | states[1]})
        for share in (0, 1):
            rows = linear_rows(top, base + f"u_sec_l{share}.")
            check_rows(rows)
            if reference is not None:
                require(reference == rows, "linear matrices differ")
            reference = rows
    must_fail(check_rows, [reference[1], *reference[1:]])
    # Identity has full rank but fails the independent fourth-vector check.
    must_fail(check_rows, [1 << i for i in range(320)])
    return dict(scope="mapped pre-layout, no entropy or temporal claim",
                mask_connections=640, cross_product_registers=1280,
                linear_maps=4, linear_rank=320, rank_four_checks=1280,
                controls=["duplicate mask", "crossed register", "duplicate row", "identity"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=Path("build/synth"))
    print(json.dumps(audit(parser.parse_args().folder), indent=2))
