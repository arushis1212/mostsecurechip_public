#!/usr/bin/env python3
"""Generate the localized OpenROAD changes for the extracted line_repair layout."""
import argparse
from hashlib import sha256
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent / "core"
RUN = Path("runs/line_repair")
SOURCE = RUN / "08-openroad-repairantennaspostdrt/1-openroad-drtantennarepair"
REPORT = RUN / "19-openroad-stapostpnr/max_ss_100C_1v60/checks.rpt"
HASHES = {
    SOURCE / "qed_top.def": "0f96dce697272824ddfdcd275dea9edd9198927ce11249e341d05b3b49b0967a",
    SOURCE / "qed_top.nl.v": "934b43fd0ac28c74944b7b2340e06b7609d2554aea1b29824ad941567b3a2065",
    SOURCE / "qed_top.odb": "23970d9d58637a7d178b608929d51887c2b5dfd88d50977cb5f1e7476f68ac35",
    REPORT: "eae2d3924d13b2fdb5ae7906df4198ff10b22215fa2c357c42cfccd0ad9208e4",
    Path("build/tt.lib"): "8e78e14442062dba34d414fca6490b2f6b96038d4510d1438ca44fee31487135",
}
EXPECTED = "1397896478b147522053c385a3d628ba31fed94ff24670e8c932da6c96e62dd3"


def script(root):
    for path, expected in HASHES.items():
        if sha256((root / path).read_bytes()).hexdigest() != expected:
            raise ValueError(f"Changed checkpoint at {path}. Review the new drivers and locations.")
    text = (root / SOURCE / "qed_top.def").read_text()
    sites = re.findall(r" - (\S+) sky130[^\n]* PLACED \( (\d+) (\d+) \)", text)
    xy = {name: (int(x)/1000, int(y)/1000) for name, x, y in sites}
    nl = (root / SOURCE / "qed_top.nl.v").read_text()
    cells = {}
    for kind, name, body in re.findall(r"sky130_fd_sc_hd__(\w+)\s+(\S+)\s+\(([^;]+)\);", nl):
        cells[name.lstrip(chr(92))] = kind, dict(re.findall(r"\.(\w+)\(([^)]+)\)", body))
    violations = [line.split()[0] for line in (root / REPORT).read_text().splitlines()
                  if "VIOLATED" in line]
    nets = {cells[name][1][pin] for name, pin in (item.rsplit("/", 1) for item in violations)}
    drivers = {net: (name, kind) for name, (kind, pins) in cells.items()
               for p, net in pins.items() if p in ("X", "Y", "Q") and net in nets}
    if len(violations) != 245 or len(drivers) != 68 or drivers.keys() != nets:
        raise ValueError("unexpected slew report or missing driver")

    # Partition the long met1 segment. Keep the three existing antenna
    # diodes on the receiving side with the D input they were placed near.
    lines = [
        "read_liberty build/tt.lib", f"read_db {SOURCE}/qed_top.odb",
        "set_routing_layers -signal met1-met5 -clock met1-met5",
        "set_global_routing_layer_adjustment met1-met5 0.3",
        "global_route -start_incremental",
        "insert_buffer -buffer_cell sky130_fd_sc_hd__clkbuf_2 -load_pins "
        "{_097427_/D ANTENNA_129/DIODE ANTENNA_128/DIODE ANTENNA_46/DIODE} "
        "-location {732 986} -buffer_name split_m1 -net_name net_split_m1",
    ]
    for net, (name, kind) in sorted(drivers.items()):
        family, size = kind.rsplit("_", 1)
        if family in ("o41ai", "dlymetal6s2s", "clkdlybuf4s50"):
            # Retain the intentional delay cells and the largest O41AI.
            x, y = xy[name]
            loads = [n + "/" + pin for n, (_, pins) in cells.items()
                     for pin, w in pins.items() if w == net and n != name and pin != "DIODE"]
            pins = " ".join(loads)
            lines.append(f"insert_buffer -buffer_cell sky130_fd_sc_hd__clkbuf_4 -load_pins "
                         f"{{{pins}}} -location {{{x:.2f} {y:.2f}}} -buffer_name split_{name} "
                         f"-net_name net_split_{name}")
        else:
            drive = 4 if family in ("clkbuf", "buf", "lpflow_isobufsrc") or size == "2" else 2
            lines.append(f"replace_cell {name} sky130_fd_sc_hd__{family}_{drive}")
    lines.extend(["detailed_placement -max_displacement {100 50}", "check_placement -verbose",
                  "global_route -end_incremental", "write_db build/eco4/qed_top.odb",
                  "write_def build/eco4/qed_top.def", "write_verilog build/eco4/qed_top.nl.v"])
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core", type=Path, default=ROOT, help="directory with local checkpoints")
    result = script(parser.parse_args().core)
    if sha256(result.encode()).hexdigest() != EXPECTED:
        raise SystemExit("Generated repair differs from the tested change list")
    print(result, end="")
