#!/usr/bin/env python3
"""Checks that regress.py cannot report a false pass."""
import json, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest.mock import patch
import regress

RUNNER = Path(__file__).with_name("regress.py")
DUT = "module d(input logic clk, output logic [3:0] q);\n initial q=0;\n always_ff @(posedge clk) if (q!=%d) q<=q+1;\n always_comb assert(q<=9);\nendmodule\n"
SBY = "[options]\nmode %s\ndepth %d\n[engines]\nsmtbmc yices\n[script]\nread -formal %s\nprep -top d\n[files]\n%s\n"
TB = 'module %s; initial begin %s end endmodule\n'


class Runner(unittest.TestCase):
    def test_missing_or_repeated_task(self):
        result = "SBY 12:00:00 [dir/work_a] DONE (PASS, rc=0)\n"
        with tempfile.TemporaryDirectory() as d:
            for log in (result, result * 2):
                with patch.object(regress, "run", side_effect=[(0, "a\nb\n"), (0, log)]):
                    ok, _ = regress.formal_job(Path(d), Path("multi.sby"), "PASS")
                    self.assertFalse(ok)

    def test_verdicts(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d) / "r"
            for sub in ("rtl", "dv", "formal/mutants"):
                (root / sub).mkdir(parents=True)
            tbs = {"tb_good": '$display("TEST PASSED"); $finish;', "tb_silent": "$finish;",
                   "tb_mixed": '$display("TEST FAILED"); $display("TEST PASSED"); $finish;',
                   "tb_fatal": '$display("TEST PASSED"); $fatal(1);', "tb_syntax": "nonsense("}
            for n, body in tbs.items():
                (root / f"dv/{n}.sv").write_text(TB % (n, body))
            (root / "dv/tb_vgood.sv").write_text("// SIM: verilator\n" + TB % ("tb_vgood", tbs["tb_good"]))
            (root / "dv/tb_hang.sv").write_text("// TIMEOUT: 2\nmodule tb_hang; initial forever #1; endmodule\n")
            (root / "rtl/ok.sv").write_text(DUT % 9)
            (root / "rtl/bug.sv").write_text(DUT % 11)
            def sby(path, mode, depth, f, up):
                (root / path).write_text(SBY % (mode, depth, f, f"{up}/rtl/{f}"))
            sby("formal/f_ok.sby", "prove", 5, "ok.sv", "..")
            sby("formal/f_bug.sby", "prove", 15, "bug.sv", "..")
            sby("formal/f_unknown.sby", "prove", 5, "bug.sv", "..")
            sby("formal/mutants/m_caught.sby", "prove", 15, "bug.sv", "../..")
            sby("formal/mutants/m_missed.sby", "prove", 5, "ok.sv", "../..")
            sby("formal/mutants/m_unknown.sby", "prove", 5, "bug.sv", "../..")
            out = Path(d) / "o.json"
            p = subprocess.run([sys.executable, str(RUNNER), "-j", "3", "--root", str(root), "--build", d + "/b", "--json", str(out)],
                               stdout=subprocess.PIPE, text=True)
            got = {r["name"] for r in json.loads(out.read_text()) if r["ok"]}
            self.assertEqual(got, {"tb_good", "tb_vgood", "f_ok", "m_caught"}, p.stdout)
            self.assertNotEqual(p.returncode, 0)

    def test_no_match_is_an_error(self):
        with tempfile.TemporaryDirectory() as d:
            p = subprocess.run([sys.executable, str(RUNNER), "--root", d, "--build", d + "/b"], stderr=subprocess.PIPE)
            self.assertNotEqual(p.returncode, 0)


if __name__ == "__main__":
    unittest.main()
