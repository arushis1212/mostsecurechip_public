#!/usr/bin/env python3
"""Report post-route connectivity and extracted timing, retaining all failures."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import check_layout
import compare
import reset_tree
import timing_inputs


def add_layout(record, final):
    metrics = json.loads((final / "metrics.json").read_text())
    views = ["gds/qed_top.gds", "mag_gds/qed_top.magic.gds",
             "klayout_gds/qed_top.klayout.gds", "nl/qed_top.nl.v"]
    hashes = {}
    for name in views:
        path = final / name
        compare.check(path.stat().st_size > 0, f"empty {name}")
        hashes[name] = sha256(path.read_bytes()).hexdigest()
    compare.check(hashes["nl/qed_top.nl.v"] == record["comparison"]["physical_sha256"],
                  "layout netlist differs from extracted result")
    for corner, row in record["timing"].items():
        for k, v in row.items():
            compare.check(metrics[f"{k}__corner:{corner}"] == v, f"mismatched result {corner} {k}")
    record["scope"] = "routed layout, geometry, LVS, extracted timing and connectivity"
    record["layout_hashes"] = hashes
    record["final_counts"] = {k: metrics[k] for k in check_layout.ZERO}
    for k, v in record["final_counts"].items():
        if v != 0 and k not in record["failing_checks"]:
            record["failing_checks"].append(k)
    for kind in ("setup", "hold"):
        key = f"timing__{kind}__ws"
        if metrics[key] < 0:
            record["failing_checks"].append(key)


def report(mapped, run):
    (sta,) = run.glob("*-openroad-stapostpnr/state_out.json")
    state = json.loads(sta.read_text())
    metrics = state["metrics"]
    path = Path(state["nl"])
    compare.check(path.parent.parent.name == run.name, "unexpected netlist origin")
    nl = run / path.parent.name / path.name
    result = compare.audit(mapped, nl)
    resets = reset_tree.audit(nl)
    loops = check_layout.rings(nl.read_text(), False)
    keys = ["timing__setup__ws", "timing__hold__ws"]
    keys.extend(k for k in check_layout.ZERO if k.startswith(("timing__", "design__max_")))
    corners = {}
    failures = []
    for key in keys:
        check_layout.corner_values(metrics, key)
    for corner in sorted(check_layout.CORNERS):
        row = {key: metrics[f"{key}__corner:{corner}"] for key in keys}
        corners[corner] = row
        for key, value in row.items():
            if (value < 0 if key.endswith("__ws") else value != 0):
                failures.append(f"{corner} {key}")
    routing = {k: metrics[k] for k in check_layout.ZERO if k.startswith(("route__", "antenna__"))}
    failures.extend(k for k, v in routing.items() if v != 0)
    return dict(scope="routed, extracted timing and digital connectivity only",
                mapped_sha256=sha256(mapped.read_bytes()).hexdigest(),
                routing=routing, timing=corners, failing_checks=failures,
                ring_lengths=loops, comparison=result, reset=resets,
                timing_inputs=timing_inputs.audit(run, nl))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mapped", type=Path)
    parser.add_argument("run", type=Path)
    parser.add_argument("--include-final", action="store_true",
                        help="also check both GDS streams, geometry and LVS results")
    args = parser.parse_args()
    record = report(args.mapped, args.run)
    if args.include_final:
        add_layout(record, args.run / "final")
    print(json.dumps(record, indent=2, allow_nan=False))
    if record["failing_checks"]:
        raise SystemExit("Routed checkpoint has failing checks. See failing_checks in the report.")
