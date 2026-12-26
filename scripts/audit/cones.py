#!/usr/bin/env python3
"""Count register-bounded fan-in classes in each mapped copy (S1 screen)."""
import argparse
from collections import Counter
from functools import lru_cache
import json
from pathlib import Path
from netlist import graph, require


def classify(labels):
    data = {(kind, share, bit) for kind, share, bit in labels if kind != "mask"}
    if not data:
        return "no labeled data"
    if len({share for _, share, _ in data}) == 1:
        return "one share domain"
    if len(data) == 2 and {kind for kind, _, _ in data} == {"o"}:
        if len({bit for _, _, bit in data}) == 1:
            return "paired output"
    # The only admissible cross-domain products are the specified A,B
    # pair and optional mask / register feedback of that very gadget.
    for domain in (0, 1):
        a = [i for k, d, i in data if k == "s" and d == domain]
        if len(a) == 1:
            g = (a[0] - 64) % 320
            pair = {("s", domain, a[0]), ("s", 1 - domain, (g + 128) % 320)}
            if pair <= labels <= pair | {("mask", None, g), ("c", domain, g)}:
                return "one cross product"
    # The public message mux can feed share 0 from either half of the
    # payload. This checks index sets only, not a leakage theorem.
    if all(d == 0 or k == "rx" for k, d, _ in data):
        left = {i for k, d, i in data if d == 0 and k in ("rx", "w")}
        right = {i for k, d, i in data if d == 1}
        if not left & right:
            if all(k == "rx" for k, _, _ in data):
                return "disjoint payload indices"
            return "mixed public path, review required"
    return "unclassified"


def screen(top, drv, flops, local, copy):
    dp = f"u_{copy}.u_dp."
    base = dp + "u_ascon."
    labeled = {}

    def mark(name, kind, share, width, offset=0):
        bits = top["netnames"][name]["bits"]
        require(len(bits) == width, f"wrong width {name}")
        for i, b in enumerate(bits):
            require(b in flops and b not in labeled, f"unexpected source {name}")
            labeled[b] = (kind, share, i + offset)

    for d in (0, 1):
        for kind in ("ka", "ks", "w", "o"):
            mark(dp + f"u_sec_{kind}{d}.r", kind, d, 64 if kind == "o" else 256)
        mark(base + f"u_sec_s{d}.r", "s", d, 320)
        for i in range(320):
            prefix = base + f"g_w[{i//64}].g_b[{i%64}].u_sec_and."
            for kind in ("i", "c"):
                mark(prefix + f"{kind}{d}", kind, d, 1, i)
    mark(base + "zbuf", "mask", None, 320)
    for d, name in enumerate(("pl", dp + "root_share1")):
        for i, b in enumerate(top["netnames"][name]["bits"][:256]):
            require(b in flops and b not in labeled, "unexpected payload mapping")
            labeled[b] = ("rx", d, i)
    require(len(labeled) == 4416, "incomplete source labels")

    @lru_cache(None)
    def inputs(bit):
        if bit in flops or bit not in drv:
            return frozenset([labeled[bit]]) if bit in labeled else frozenset()
        return frozenset().union(*(inputs(x) for x in drv[bit]))

    counts = Counter(classify(inputs(b)) for b in local - flops)
    require(sum(counts.values()) == len(local - flops), "not all gate outputs visited")
    return dict(sorted(counts.items()))


def audit(folder):
    modules = json.loads((folder / "topflat.json").read_bytes())["modules"]
    drivers, flops, owned = graph(modules)
    counts = {c: screen(modules["qed_top"], drivers, flops, owned["u_" + c], c) for c in "ab"}
    require(classify({("rx", 0, 15), ("rx", 1, 15)}) == "unclassified", "index control")
    require(classify({("s", 0, 1), ("s", 1, 1)}) == "unclassified", "product control")
    for copy, tally in counts.items():
        require("unclassified" not in tally, f"unclassified cones in copy {copy}: {tally}")
    return {"scope": "pre-layout copy logic only, mixed public paths need review", "counts": counts}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=Path("build/synth"))
    print(json.dumps(audit(parser.parse_args().folder), indent=2))
