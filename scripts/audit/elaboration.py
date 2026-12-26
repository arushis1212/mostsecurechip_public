#!/usr/bin/env python3
"""Match elaborated QED_RO RTL to the serialized physical input or a routed netlist."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import tempfile

from mapping import compare, cut, encode, require


def labels(path, scalar):
    top = json.loads(path.read_bytes())["modules"]["qed_top"]
    q = {cell["connections"]["Q"][0]: name for name, cell in top["cells"].items()
         if "Q" in cell["connections"]}
    require(len(q) == 11698, "wrong storage count")
    names = {}
    for name, net in top["netnames"].items():
        bits = net["bits"]
        for i, bit in enumerate(bits):
            if bit not in q:
                continue
            require(not net.get("offset") and not net.get("upto"), "unexpected index range")
            if scalar:
                require(len(bits) == 1, "expected scalar Verilog")
                labels = [name]
            else:
                labels = [f"{name}[{i}]"]
                if len(bits) == 1:
                    labels.append(name)
            for label in labels:
                require(label not in names or names[label] == q[bit], "ambiguous alias")
                names[label] = q[bit]
    return names


def run(work, routed=False):
    rtl = labels(work / "pre.json", False)
    physical = labels(work / "scalar.json", True)
    ids = {rtl[n]: n for n in physical}
    aliases = {v: k for k, v in physical.items()}
    require(len(ids) == len(aliases) == len(physical) == 11698, "nonbijective Q names")
    # Each unknown bit of every mux input is free even if a common origin
    # would have allowed some of them to be identified.
    free = 23228
    gold, a = cut(work, "pre", ids, free)
    encode(work, "generic", gold)
    del gold
    source = "routed" if routed else "scalar"
    mapped, b = cut(work, source, aliases, free)
    require(a == b, "different interfaces or resets")
    # OpenROAD emits alphabetized ports. Restore reference order by exact
    # name after checking the full direction and width map. Still require
    # equal ordered AIG symbols before invoking ABC.
    top = mapped["modules"]["qed_top"]
    top["ports"] = {name: top["ports"][name] for name in a[0]}
    encode(work, "mapped", mapped)
    compare(work, "mapped", free)
    ports = mapped["modules"]["qed_top"]["ports"]
    ports["cec_data"]["bits"][0] = ports["clk"]["bits"][0]
    encode(work, "wrong", mapped)
    compare(work, "wrong", free)
    endpoint = "routed netlist" if routed else "serialized physical input"
    return dict(scope=f"elaborated RTL through {endpoint}, oscillator NAND outputs free",
                flops=len(ids), free_undefined_bits=free, rings=len(a[2]),
                result="equivalent", control="clock on data input rejected")


def audit(folder, routed=None):
    with tempfile.TemporaryDirectory(dir=folder) as td:
        work = Path(td)
        files = ("elaborated.json", "tt.lib", "qed_top.nl.v")
        for name in files:
            (work / name).symlink_to((folder / name).resolve())
        cmd = ("read_json elaborated.json; hierarchy -top qed_top; opt_clean; memory_map; "
               "opt_clean; techmap; opt_clean; write_json pre.json; design -reset; "
               "read_liberty -lib -ignore_miss_func tt.lib; read_verilog -sv qed_top.nl.v; "
               "hierarchy -check -top qed_top; check -assert; write_json scalar.json")
        if routed:
            # The physical libraries omit unconnected fill and substrate tap
            # cells. Remove only exact, pinless instances. Keep clock loads,
            # tie cells, antenna diodes and all connected logic in the input.
            raw = routed.read_bytes()
            clean = re.sub(r"(?m)^[ \t]*sky130_fd_sc_hd__(?:tapvpwrvgnd_1|fill_[12])"
                           r"[ \t]+\S+[ \t]+\(\);[ \t]*$", "", raw.decode())
            (work / "routed.v").write_text(clean)
            cmd += ("; design -reset; read_liberty -lib -ignore_miss_func tt.lib; "
                    "read_verilog -sv routed.v; hierarchy -check -top qed_top; "
                    "check -assert; write_json routed.json")
        proc = subprocess.run(["yosys", "-Q", "-p", cmd], cwd=work, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
        require(proc.returncode == 0, proc.stdout[-1200:])
        hashes = {p: sha256((folder / p).read_bytes()).hexdigest() for p in files}
        if routed:
            hashes["routed"] = sha256(raw).hexdigest()
        return dict(**run(work, bool(routed)), sha256=hashes)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--routed", type=Path, help="check this final netlist directly")
    args = parser.parse_args()
    print(json.dumps(audit(args.folder, args.routed), indent=2))
