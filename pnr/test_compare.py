"""The structural comparator should tolerate only the intended transformations."""
import unittest
from compare import parse, compare

BASE = """
module qed_top(clk, rst, a, b, y);
input clk;
input rst;
input a;
input b;
output y;
wire d;
sky130_fd_sc_hd__nand2_1 n (.A(a), .B(b), .Y(d));
sky130_fd_sc_hd__dfrtp_1 f (.D(d), .CLK(clk), .RESET_B(rst), .Q(y));
endmodule
"""


class ComparatorChecks(unittest.TestCase):
    def test_buffers_and_sizing(self):
        revised = BASE.replace(".CLK(clk)", ".CLK(branch)").replace("dfrtp_1", "dfrtp_2")
        revised = revised.replace(".A(a), .B(b)", ".A(b), .B(a)")
        revised = revised.replace("endmodule", """
wire branch;
sky130_fd_sc_hd__clkbuf_4 root (.A(clk), .X(hold));
wire hold;
sky130_fd_sc_hd__dlygate4sd3_1 dly (.A(hold), .X(branch));
endmodule""")
        self.assertEqual(compare(parse(BASE), parse(revised))["flops"], 1)

    def test_grouped_inputs(self):
        for family in ("a2111oi", "o2111ai"):
            base = BASE.replace("nand2", family).replace(
                ".A(a), .B(b)", ".A1(a), .A2(b), .B1(rst), .C1(clk), .D1(a)")
            swapped = base.replace(".B1(rst), .C1(clk)", ".B1(clk), .C1(rst)")
            compare(parse(base), parse(swapped))
            crossed = base.replace(".A2(b), .B1(rst)", ".A2(rst), .B1(b)")
            with self.assertRaises(ValueError):
                compare(parse(base), parse(crossed))

    def test_reject_changes(self):
        for before, after in [("CLK(clk)", "CLK(a)"), ("RESET_B(rst)", "RESET_B(b)"),
                              (".D(d)", ".D(a)"), ("nand2", "and2"), (".A(a)", ".A(b)"),
                              ("wire d;", "assign d = b;"), (".Y(d)", ".Y(y)"),
                              ("dfrtp", "dfstp"), (".Q(y)", ".Q(other)")]:
            with self.subTest(change=after), self.assertRaises(ValueError):
                compare(parse(BASE), parse(BASE.replace(before, after)))


if __name__ == "__main__":
    unittest.main()
