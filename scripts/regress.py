#!/usr/bin/env python3
"""Parallel regression runner.

Simulation: dv/**/tb_*.sv, header comments:
    // FILES: rtl/a.sv rtl/b.sv      (repo-relative, in compile order)
    // SIM: iverilog | verilator     (default iverilog)
    // TIMEOUT: seconds              (default 300)
  Passes only if it exits 0, prints "TEST PASSED", and never prints "TEST FAILED".
Formal: formal/*.sby          every task must end DONE (PASS
Mutants: formal/mutants/*.sby every task must end DONE (FAIL  (a planted bug must be caught)
UNKNOWN, TIMEOUT, ERROR or missing results always count as failures.
"""
import argparse, concurrent.futures as cf, json, os, re, subprocess, sys, tempfile, time
from pathlib import Path

DEFAULT_TIMEOUT_S = 300
FORMAL_TIMEOUT_S = 1800


def header(path, key, default=""):
    m = re.search(rf"^//\s*{key}:\s*(.+)$", path.read_text(), re.M)
    return m.group(1).strip() if m else default


def run(cmd, cwd, timeout):
    try:
        p = subprocess.run(cmd, cwd=cwd, timeout=timeout, text=True, errors="replace",
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        return p.returncode, p.stdout
    except subprocess.TimeoutExpired as e:
        out = e.stdout or b""
        return 124, (out.decode(errors="replace") if isinstance(out, bytes) else out) + "\nTIMEOUT"
    except OSError as e:
        return 127, f"cannot run {cmd[0]}: {e}"


def sim_job(root, build, tb):
    out = build / "sim" / tb.stem
    out.mkdir(parents=True, exist_ok=True)
    files = [str(root / f) for f in header(tb, "FILES").split()] + [str(tb)]
    timeout = int(header(tb, "TIMEOUT", str(DEFAULT_TIMEOUT_S)))
    inc = str(root / "rtl")
    if header(tb, "SIM", "iverilog") == "verilator":
        exe = out / "obj" / f"V{tb.stem}"
        comp = ["verilator", "--binary", "--timing", "--assert", "-Wno-fatal", "-O3", "-j", "2",
                f"-I{inc}", "--top-module", tb.stem, "-Mdir", str(out / "obj"), *files]
        exe_cmd = [str(exe)]
    else:
        comp = ["iverilog", "-g2012", f"-I{inc}", "-s", tb.stem, "-o", str(out / "t.vvp"), *files]
        exe_cmd = ["vvp", "-n", str(out / "t.vvp")]
    rc, log = run(comp, root, timeout)
    if rc == 0:
        rc, sim_log = run(exe_cmd, root, timeout)
        log += sim_log
    (out / "log.txt").write_text(log)
    return rc == 0 and "TEST PASSED" in log and "TEST FAILED" not in log, log


def formal_job(build, sby, want):
    out = build / "formal" / want / sby.stem
    out.mkdir(parents=True, exist_ok=True)
    rc, tasks = run(["sby", "--dumpdefaults", sby.name], sby.parent, 30)
    if rc:
        (out / "log.txt").write_text(tasks)
        return False, tasks
    # A killed process can leave a partial log containing only passing tasks.
    names = tasks.split() or [""]
    expected = sorted("work_" + name if name else "work" for name in names)
    rc, log = run(["sby", "-j", "1", "-f", "--prefix", str(out / "work"), sby.name],
                  sby.parent, FORMAL_TIMEOUT_S)
    done = re.findall(r"\[([^\]]+)\] DONE \((\w+)", log)
    actual = sorted(Path(path).name for path, _ in done)
    if actual != expected:
        log += f"\nExpected task directories {expected}, got {actual}\n"
    (out / "log.txt").write_text(log)
    # An expected FAIL exits 0 with 'expect fail', otherwise 2.
    return (rc == 0 or (want == "FAIL" and rc == 2)) and actual == expected and all(
        status == want for _, status in done), log


def collect(root, build, pattern):
    jobs = [("sim", tb, lambda t=tb: sim_job(root, build, t)) for tb in sorted(root.glob("dv/**/tb_*.sv"))]
    jobs += [("formal", s, lambda t=s: formal_job(build, t, "PASS")) for s in sorted(root.glob("formal/*.sby"))]
    jobs += [("mutant", s, lambda t=s: formal_job(build, t, "FAIL")) for s in sorted(root.glob("formal/mutants/*.sby"))]
    return [j for j in jobs if re.search(pattern, f"{j[0]}/{j[1].stem}")]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pattern", nargs="?", default=".", help="regex on kind/name, e.g. sim/ or keccak")
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 4) - 2))
    ap.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    ap.add_argument("--build", type=Path, help="build dir without spaces")
    ap.add_argument("--json", type=Path)
    a = ap.parse_args()
    build = (a.build or Path(os.environ.get("CHIP_BUILD") or tempfile.mkdtemp(prefix="chip_"))).resolve()
    if " " in str(build):
        sys.exit("build dir must not contain spaces")
    jobs = collect(a.root.resolve(), build, a.pattern)
    if not jobs:
        sys.exit("no tests matched")

    def timed(job):
        t = time.time()
        ok, log = job[2]()
        return job[0], job[1].stem, ok, round(time.time() - t, 1), log

    results = []
    with cf.ThreadPoolExecutor(a.j) as ex:
        for f in cf.as_completed([ex.submit(timed, j) for j in jobs]):
            kind, name, ok, secs, log = f.result()
            results.append(dict(kind=kind, name=name, ok=ok, seconds=secs))
            print(f"{'ok  ' if ok else 'FAIL'} {kind}/{name} {secs}s", flush=True)
            if not ok:
                print("    " + "\n    ".join(log.splitlines()[-12:]), flush=True)
    bad = [r for r in results if not r["ok"]]
    if a.json:
        a.json.write_text(json.dumps(sorted(results, key=lambda r: (r["kind"], r["name"])), indent=1) + "\n")
    print(f"{len(results) - len(bad)}/{len(results)} passed; logs in {build}")
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
