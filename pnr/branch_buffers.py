#!/usr/bin/env python3
"""Emit the experimental OpenROAD buffer changes for the recorded checkpoint."""
from hashlib import sha256
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent / "core"
STEP = Path("runs/corner_repair/04-openroad-resizertimingpostgrt")
HASHES = {
    "qed_top.def": "dc6187681fb95c49fde757dabfc15e01b3d7ba15a7591cc3b96eb41c1cb607ac",
    "qed_top.odb": "e3b0dc369d0ba65db3756c9f63997980a966134f86032e0fb8c6e72cdc68b46e",
}
EXPECTED = "687d22a60df7b76ba0f8c69726f0e0bade3f7ba8e532053e2e3ab834f2424993"


def commands(text):
    sites = re.findall(r' - (\S+) sky130[^\n]* PLACED \( (\d+) (\d+) \)', text)
    xy = {n: (int(x)/1000, int(y)/1000) for n, x, y in sites}
    lines = ["read_liberty build/tt.lib", f"read_db {STEP}/qed_top.odb"]

    def buffer(name, cells, x, y, size):
        pins = " ".join(cells)
        lines.append(f"insert_buffer -buffer_cell sky130_fd_sc_hd__clkbuf_{size} "
                     f"-load_pins {{{pins}}} -location {{{x:.2f} {y:.2f}}} "
                     f"-buffer_name eco_{name} -net_name eco_net_{name}")

    # Split the long clock stem, then split each of eight branches into
    # two groups of four sinks. Start halfway to each group's centroid.
    buffer("entry", ["clkbuf_0_clk/A"], 110, 1130, 16)
    buffer("center", ["clkbuf_0_clk/A"], 380, 865, 16)
    for i in range(8):
        x, y = xy[f"clkbuf_3_{i}_0_clk"]
        for j in range(2):
            start = 8*i + 4*j
            cells = [f"clkbuf_6_{k}_0_clk" for k in range(start, start+4)]
            cx, cy = [sum(xy[n][a] for n in cells)/4 for a in (0, 1)]
            buffer(f"branch_{i}_{j}", [n+"/A" for n in cells], (x+cx)/2, (y+cy)/2, 16)

    # A222OI has only one available drive strength in this library.
    drivers = set(re.findall(r" - (\S+) sky130_fd_sc_hd__a222oi_1 ", text))
    nets = text.split("\nNETS ")[-1].split("END NETS")[0]
    hits = set()
    for row in nets.split(";"):
        if " Y )" not in row:
            continue
        pins = re.findall(r"\( (\S+) (\w+) \)", row)
        for driver, pin in pins:
            if driver in drivers and pin == "Y":
                (load, port), = [(n, k) for n, k in pins if n != driver]
                buffer("data"+driver, [load+"/"+port], *xy[driver], 2)
                hits.add(driver)
    if hits != drivers or len(drivers) != 164:
        raise ValueError("unexpected A222OI inventory")
    lines.append("replace_cell wire31799 sky130_fd_sc_hd__clkbuf_4")
    wires = re.findall(r" - (wire\d+) sky130_fd_sc_hd__(clkbuf|buf)_1 ", text)
    for name, kind in wires:
        if name != "wire31799":
            lines.append(f"replace_cell {name} sky130_fd_sc_hd__{kind}_4")
    lines.extend(["detailed_placement -max_displacement {500 100}", "check_placement -verbose",
                  "write_db build/eco3/qed_top.odb", "write_def build/eco3/qed_top.def",
                  "write_verilog build/eco3/qed_top.nl.v"])
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    for name, expected in HASHES.items():
        if sha256((ROOT / STEP / name).read_bytes()).hexdigest() != expected:
            raise SystemExit(f"Checkpoint mismatch for {name}. Review placement and names first.")
    script = commands((ROOT / STEP / "qed_top.def").read_text())
    if sha256(script.encode()).hexdigest() != EXPECTED:
        raise SystemExit("buffer script differs from the tested version")
    print(script, end="")
