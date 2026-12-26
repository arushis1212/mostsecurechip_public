"""Negative controls for annotations and constraints."""
from pathlib import Path
import unittest

from timing_inputs import constraints, unloaded


class TimingChecks(unittest.TestCase):
    def test_constraints(self):
        sdc = Path(__file__).with_name("reviewed.sdc").read_text()
        constraints(sdc)
        constraints("# Generated on a different day\n" + sdc)
        for before, after in (("25.0000", "30.0000"), ("0.7500", "1.0000"),
                              ("set_propagated_clock", "#set_propagated_clock")):
            with self.subTest(before=before), self.assertRaises(ValueError):
                constraints(sdc.replace(before, after))

    def test_exclusions(self):
        cells = """module qed_top (clk, out);
        input clk;
        output out;
        sky130_fd_sc_hd__buf_2 a (.A(clk), .X(tmp));
        sky130_fd_sc_hd__conb_1 b (.HI(hi));
        sky130_fd_sc_hd__clkbuf_1 clkload0 (.A(clk));
        sky130_fd_sc_hd__buf_2 c (.A(hi), .X(out));
        endmodule"""
        unused = {"a/X", "b/LO", "clkload0/X"}
        self.assertEqual(unloaded(cells, unused), dict(open_pins=2, no_loads=1))
        for path in ("b/HI", "c/X", "a/A", "missing/X"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                unloaded(cells, unused | {path})
        with self.assertRaisesRegex(ValueError, "live net"):
            unloaded(cells.replace(".A(hi)", ".A(tmp)"), unused)


if __name__ == "__main__":
    unittest.main()
