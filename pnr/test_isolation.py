"""Traversal tests with renamed gates, sequential feedback and a buffer."""
import unittest

from compare import parse
from isolation import bridge
from test_compare import BASE


def fixture():
    ports = {name: dict(direction="input" if n < 4 else "output", bits=[n])
             for n, name in enumerate(("clk", "rst", "a", "b", "y"))}

    def gate(kind, **pins):
        return dict(type="sky130_fd_sc_hd__" + kind + "_1",
                    connections={k: [v] for k, v in pins.items()})

    return dict(ports=ports, cells={
        "logic": gate("nand2", A=4, B=3, Y=5),
        "buf": gate("buf", A=5, X=6),
        "reg": gate("dfrtp", D=6, RESET_B=1, CLK=0, Q=4),
    })


class IsolationChecks(unittest.TestCase):
    def test_feedback(self):
        scalar = BASE.replace(".A(a)", ".A(y)")
        self.assertEqual(bridge(fixture(), parse(scalar, canonical=False)), 2)
        for text in (BASE, scalar.replace("B(b)", "B(a)"), scalar.replace("CLK(clk)", "CLK(b)"),
                     scalar.replace("nand2", "and2"), scalar.replace("A(y), .B(b)", "A(b), .B(y)")):
            with self.subTest(text=text), self.assertRaises(ValueError):
                bridge(fixture(), parse(text, canonical=False))
        top = fixture()
        top["cells"]["buf"]["connections"]["A"] = [6]
        with self.assertRaisesRegex(ValueError, "buffer loop"):
            bridge(top, parse(scalar, canonical=False))


if __name__ == "__main__":
    unittest.main()
