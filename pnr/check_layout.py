#!/usr/bin/env python3
"""Check LibreLane results. Reject missing metrics and missing ring stages."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re

CORNERS = frozenset(f"{rc}_{pvt}" for rc in ("min", "nom", "max")
                    for pvt in ("tt_025C_1v80", "ss_100C_1v60", "ff_n40C_1v95"))

ZERO = (
    "design__max_fanout_violation__count",
    "route__drc_errors", "magic__drc_error__count", "klayout__drc_error__count",
    "design__lvs_error__count", "design__lvs_device_difference__count",
    "design__lvs_net_difference__count", "design__lvs_property_fail__count",
    "design__lvs_unmatched_device__count", "design__lvs_unmatched_net__count",
    "design__lvs_unmatched_pin__count", "design__xor_difference__count",
    "route__antenna_violation__count", "antenna__violating__pins", "antenna__violating__nets",
    "timing__setup_vio__count", "timing__hold_vio__count",
    "design__max_slew_violation__count", "design__max_cap_violation__count",
    "timing__unannotated_net_filtered__count",
)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def corner_values(metrics, key):
    prefix = key + "__corner:"
    values = {k[len(prefix):]: v for k, v in metrics.items() if k.startswith(prefix)}
    require(values.keys() == CORNERS, f"wrong corners for {key}")
    return list(values.values())


def check_metrics(metrics):
    for key in ZERO:
        require(metrics.get(key) == 0, f"{key} missing or nonzero: {metrics.get(key)}")
        if key.startswith(("timing__", "design__max_")):
            require(all(v == 0 for v in corner_values(metrics, key)), f"nonzero {key} corner")
    worst = {}
    for kind in ("setup", "hold"):
        main = f"timing__{kind}__ws"
        corners = corner_values(metrics, main)
        require(all(math.isfinite(x) and x >= 0 for x in [metrics[main], *corners]),
                f"{kind} slack failed")
        worst[kind] = min(corners)
    return worst


def rings(netlist, probe):
    # OpenROAD's scalar, unpowered Verilog. Check connected pins, not comments.
    cells = {}
    for kind, name, body in re.findall(r"sky130_fd_sc_hd__(\w+)\s+(\S+)\s+\(([^;]+)\);", netlist):
        name = name.lstrip(chr(92))
        if "u_ro." not in name and "u_ring/" not in name and not kind.startswith("df"):
            continue
        require(name not in cells, f"duplicate instance {name}")
        pins = {pin: net.strip().lstrip(chr(92)) for pin, net in re.findall(r"\.(\w+)\(([^)]+)\)", body)}
        cells[name] = (kind, pins)
    lengths = [11] if probe else [11, 13, 17, 19, 23, 29, 31, 37]
    nodes = set()
    for i, length in enumerate(lengths):
        base = "u_ring/" if probe else f"u_rng.u_src.g_ring[{i}].u_ro."
        kind, nand = cells[base + "u_nand"]
        require(kind.startswith("nand2_"), "missing ring enable NAND")
        previous = nand["Y"]
        for stage in range(1, length):
            require(previous not in nodes, f"short at {previous}")
            nodes.add(previous)
            kind, pins = cells[base + f"g_inv[{stage}].u_inv"]
            require(kind == "inv_2" and pins["A"] == previous, f"broken stage {stage}, ring {i}")
            previous = pins["Y"]
        require(previous == nand["B"] and previous not in nodes, f"broken ring {i}")
        nodes.add(previous)
    if probe:
        pair = [pins["Q"] for name, (kind, pins) in cells.items()
                if name.startswith(("u_a/", "u_b/")) and kind.startswith("dfrtp_")]
        require(len(set(pair)) == len(pair) == 2, "register pair lost")
    return lengths


def check(folder, probe):
    design = "ring_probe" if probe else "qed_top"
    nl = folder / "nl" / (design + ".nl.v")
    gds = folder / "gds" / (design + ".gds")
    metrics = json.loads((folder / "metrics.json").read_text())
    slack = check_metrics(metrics)
    lengths = rings(nl.read_text(), probe)
    require(gds.stat().st_size > 0, "empty GDS")
    return dict(design=design, timing_slack_ns=slack, ring_lengths=lengths,
                metrics={k: metrics[k] for k in ZERO},
                sha256={f.name: sha256(f.read_bytes()).hexdigest() for f in (nl, gds)})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("final", type=Path)
    parser.add_argument("--probe", action="store_true")
    args = parser.parse_args()
    print(json.dumps(check(args.final, args.probe), indent=2))
