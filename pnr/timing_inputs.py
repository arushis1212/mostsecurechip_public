"""Check the reviewed constraints and raw annotation exclusions for QED-1."""
from hashlib import sha256
import json
from pathlib import Path
import re

from check_layout import CORNERS
from compare import CELL, PORT, check


SDC = "851c1809a4232770deb031bf7f67e4f5f6b1cc581b944fcee105dfc7059efb7c"


def constraints(text):
    commands = "\n".join(s for s in text.splitlines() if not s.startswith("#")) + "\n"
    check(sha256(commands.encode()).hexdigest() == SDC, "changed timing constraints")


def unloaded(nl, excluded):
    # The caller first validates the full netlist with compare.audit.
    # Every excluded pin must be an unused output of a tie or buffer cell.
    names = {pin.rsplit("/", 1)[0] for pin in excluded}
    cells = {}
    loads = set(re.findall(r"\boutput\s+(\w+);", nl))
    for statement in nl.split(";"):
        cell = CELL.fullmatch(statement.strip())
        if not cell:
            continue
        kind, name, body = cell.groups()
        name = name.lstrip(chr(92))
        pins = {p: n.lstrip(chr(92)) for p, n in PORT.findall(body)}
        loads.update(net for pin, net in pins.items() if pin not in {"X", "Y", "Q", "LO", "HI"})
        if name in names:
            cells[name] = kind, pins
    open_pins = 0
    for path in excluded:
        name, pin = path.rsplit("/", 1)
        check(name in cells, f"unknown unannotated driver {path}")
        kind, pins = cells[name]
        check(pin in {"buf": {"X"}, "clkbuf": {"X"}, "clkinv": {"Y"},
                      "conb": {"HI", "LO"}}.get(kind, set()), f"unexpected exclusion {path}")
        if pin not in pins:
            open_pins += 1
        else:
            check(pins[pin] not in loads, f"unannotated live net {path}")
    return dict(open_pins=open_pins, no_loads=len(excluded)-open_pins)


def audit(run, physical):
    (sta,) = run.glob("*-openroad-stapostpnr")
    state = json.loads((sta / "state_out.json").read_text())
    check({p.parent.name for p in sta.glob("*/resolved.sdc")} == CORNERS,
          "incorrect timing input corners")
    check(Path(state["nl"]).name == physical.name and
          sha256(physical.read_bytes()).digest() ==
          sha256((run / Path(state["nl"]).parent.name / physical.name).read_bytes()).digest(),
          "timing netlist mismatch")
    exclusions, hashes = None, {}
    for corner in sorted(CORNERS):
        constraints((sta / corner / "resolved.sdc").read_text())
        rc = corner.split("_")[0]
        path = Path(state["spef"][rc + "_*"])
        check(path.parent.parent.parent.name == run.name and path.parent.name == rc
              and path.parent.parent.name.endswith("-openroad-rcx")
              and path.name == f"qed_top.{rc}.spef", f"wrong parasitics for {corner}")
        if rc not in hashes:
            spef = run / path.parent.parent.name / rc / path.name
            check(spef.stat().st_size > 0, "empty parasitics")
            hashes[rc] = sha256(spef.read_bytes()).hexdigest()
        log = (sta / corner / "sta.log").read_text()
        check(re.findall(r"^\+ read_spef (.+)$", log, re.M) == [str(path)],
              f"wrong SPEF read for {corner}")
        (match,) = re.findall(r"Found (\d+) unannotated drivers\.\n(.*?)"
                              r"Found (\d+) partially unannotated drivers\.", log, re.S)
        count, entries, partial = match
        pins = entries.split()
        total = state["metrics"][f"timing__unannotated_net__count__corner:{corner}"]
        check(partial == "0" and len(set(pins)) == len(pins) == int(count) == total,
              f"incomplete annotation inventory for {corner}")
        check(exclusions is None or exclusions == set(pins), "different driver exclusions")
        exclusions = set(pins)
    check(len(set(hashes.values())) == 3, "duplicate RC extraction")
    return dict(sdc_commands_sha256=SDC, spef_sha256=hashes,
                unannotated_per_corner=unloaded(physical.read_text(), exclusions))
