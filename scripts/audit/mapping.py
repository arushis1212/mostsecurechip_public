#!/usr/bin/env python3
"""One-transition comparison of generic and Liberty-mapped QED_RO logic."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import tempfile

from netlist import require


def cut(folder, source, aliases=None, free=4):
    top = json.loads((folder / (source + ".json")).read_bytes())["modules"]["qed_top"]
    cells = top["cells"]
    flops, rings = {}, {}
    for name, cell in list(cells.items()):
        k, pins = cell["type"], cell["connections"]
        if "Q" in pins:
            if source in ("generic", "pre"):
                require(k in ("$_DFF_PN0_", "$_DFF_PN1_"), f"unknown flop {k}")
                preset = k == "$_DFF_PN1_"
                clk, rst = pins["C"], pins["R"]
            else:
                family, drive = k.rsplit("_", 1)
                preset = family == "sky130_fd_sc_hd__dfstp"
                allowed = {"1"}
                if source == "routed":
                    allowed = {"1", "2"} if preset else {"1", "2", "4"}
                require((preset or family == "sky130_fd_sc_hd__dfrtp") and drive in allowed,
                        f"unknown mapped flop {k}")
                clk, rst = pins["CLK"], pins["SET_B" if preset else "RESET_B"]
            label = aliases[name] if aliases is not None else name
            flops[label] = preset, pins["Q"], pins["D"], clk, rst
        elif name.endswith(".u_ro.u_nand"):
            require(k == "sky130_fd_sc_hd__nand2_1", f"wrong ring cell {name}")
            rings[name] = pins["Y"], pins["A"], pins["B"]
        elif k != "$scopeinfo":
            continue
        del cells[name]

    require(len(flops) == 11698 and len(rings) == 8, "wrong register or oscillator count")
    ports = top["ports"]
    require(len(ports) == 11, "wrong top-level I/O count")
    for data, i, names in ((flops, 1, ["state", "data", "clock", "arst"]),
                           (rings, 0, ["osc", "enable", "feedback"])):
        for j, label in enumerate(names):
            bitlist = [data[n][i+j][0] for n in sorted(data)]
            if j == 0:
                require(len(set(bitlist)) == len(bitlist), "aliased inputs")
            ports["cec_" + label] = dict(direction="input" if j == 0 else "output", bits=bitlist)
    # Give each undefined arm an independent free input on both sides.
    unknowns = [(bits, i) for cell in cells.values() for bits in cell["connections"].values()
                for i, bit in enumerate(bits) if bit == "x"]
    require(len(unknowns) == (free if source in ("generic", "pre") else 0), "unexpected undefined bits")
    fresh = 1 + max(b for net in top["netnames"].values() for b in net["bits"] if isinstance(b, int))
    ports["cec_unknown"] = dict(direction="input", bits=list(range(fresh, fresh+free)))
    for j, (bits, i) in enumerate(unknowns):
        bits[i] = fresh + j
    # Give both designs the same ordered boundary. Yosys reconstructs internal nets.
    top["netnames"] = {k: dict(hide_name=0, bits=v["bits"], attributes={})
                       for k, v in ports.items()}
    interface = {k: (v["direction"], len(v["bits"])) for k, v in ports.items()}
    return {"modules": {"qed_top": top}}, (interface, {n: f[0] for n, f in flops.items()}, set(rings))


def encode(work, view, netlist):
    (work / f"{view}.json").write_text(json.dumps(netlist))
    commands = (f"read_json {view}.json; read_liberty -ignore_miss_func tt.lib; "
                "hierarchy -check -top qed_top; flatten; proc; opt_clean; check -assert; "
                f"techmap; opt; aigmap; write_aiger -symbols {view}.aig")
    proc = subprocess.run(["yosys", "-Q", "-p", commands], cwd=work, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    require(proc.returncode == 0, proc.stdout[-1200:])


def boundary(path, free):
    data = path.read_bytes()
    header = data.split(b"\n", 1)[0].split()
    require(header[0] == b"aig" and header[2:5] == [str(11711 + free).encode(), b"0", b"35116"],
            "unexpected AIG boundary")
    names = data[data.index(b"i0 clk\n"):].split(b"\nc\n")[0].splitlines()
    require(len(names) == 11711 + free + 35116, "incomplete AIG symbols")
    return names


def compare(work, other, free=4):
    gold = boundary(work / "generic.aig", free)
    candidate = boundary(work / (other + ".aig"), free)
    differences = [(a, b) for a, b in zip(gold, candidate) if a != b]
    require(not differences, f"AIG port order differs at {len(differences)} ports: {differences[:5]}")
    proc = subprocess.run(["yosys-abc", "-c", f"&cec -T 120 generic.aig {other}.aig"],
                          cwd=work, text=True, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=180)
    expected = "Networks are equivalent" if other == "mapped" else "Networks are NOT EQUIVALENT"
    require(proc.returncode == 0 and expected in proc.stdout, proc.stdout[-1200:])


def audit(folder):
    with tempfile.TemporaryDirectory(dir=folder) as td:
        work = Path(td)
        (work / "tt.lib").symlink_to((folder / "tt.lib").resolve())
        gold, a = cut(folder, "generic")
        encode(work, "generic", gold)
        del gold
        mapped, b = cut(folder, "topflat")
        require(a == b, "state names, reset values, rings or interface differ")
        encode(work, "mapped", mapped)
        compare(work, "mapped")
        # Replace one next-state bit by the clock input.
        ports = mapped["modules"]["qed_top"]["ports"]
        ports["cec_data"]["bits"][0] = ports["clk"]["bits"][0]
        encode(work, "wrong", mapped)
        compare(work, "wrong")
    return dict(scope="generic cells to mapped cells, oscillator NAND outputs free",
                flops=len(a[1]), rings=len(a[2]), result="equivalent",
                control="clock on data input rejected",
                sha256={p: sha256((folder / p).read_bytes()).hexdigest()
                        for p in ("generic.json", "topflat.json", "tt.lib", "qed_top.nl.v")})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(audit(parser.parse_args().folder), indent=2))
