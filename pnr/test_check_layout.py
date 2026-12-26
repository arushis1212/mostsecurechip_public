"""Physical checks must fail closed on missing or failing metrics."""
import unittest
from check_layout import CORNERS, ZERO, check_metrics


class LayoutChecks(unittest.TestCase):
    def test_required_metrics(self):
        baseline = dict.fromkeys(ZERO, 0)
        for name in ZERO:
            if name.startswith(("timing__", "design__max_")):
                for corner in CORNERS:
                    baseline[f"{name}__corner:{corner}"] = 0
        for kind in ("setup", "hold"):
            baseline[f"timing__{kind}__ws"] = 1.0
            for i in CORNERS:
                baseline[f"timing__{kind}__ws__corner:{i}"] = 1.0
        check_metrics(baseline)
        wrong = baseline.copy()
        wrong["timing__hold__ws__corner:other"] = wrong.pop("timing__hold__ws__corner:max_ss_100C_1v60")
        with self.assertRaises(ValueError):
            check_metrics(wrong)
        for name in baseline:
            missing = baseline.copy()
            missing.pop(name)
            with self.subTest(name=name):
                with self.assertRaises((ValueError, KeyError)):
                    check_metrics(missing)
                with self.assertRaises(ValueError):
                    check_metrics({**baseline, name: -1})


if __name__ == "__main__":
    unittest.main()
