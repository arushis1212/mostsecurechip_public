"""Physical checks must fail closed on missing or failing metrics."""
import unittest
from check_layout import ZERO, check_metrics


class LayoutChecks(unittest.TestCase):
    def test_required_metrics(self):
        baseline = dict.fromkeys(ZERO, 0)
        for kind in ("setup", "hold"):
            baseline[f"timing__{kind}__ws"] = 1.0
            for i in range(9):
                baseline[f"timing__{kind}__ws__corner:{i}"] = 1.0
        check_metrics(baseline)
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
