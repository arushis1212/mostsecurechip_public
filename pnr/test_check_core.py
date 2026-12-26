"""Reject mixing files from unrelated synthesis and physical runs."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from check_core import bind, digest


class EvidenceChecks(unittest.TestCase):
    def test_input_binding(self):
        with TemporaryDirectory() as td:
            folder = Path(td)
            for job, files in (
                    ("sky130_ro", ["elaborated.json", "tt.lib", "topflat.json"]),
                    ("mapping", ["generic.json", "tt.lib", "topflat.json", "qed_top.nl.v"]),
                    ("elaboration", ["elaborated.json", "tt.lib", "qed_top.nl.v"])):
                for name in files:
                    (folder / name).write_text(name)
                hashes = {name: digest(folder / name) for name in files}
                (folder / (job + ".json")).write_text(
                    json.dumps(dict(result="equivalent", sha256=hashes)))
            bind(folder, folder)
            for name in ("tt.lib", "generic.json", "elaborated.json", "topflat.json", "qed_top.nl.v"):
                with self.subTest(name=name):
                    (folder / name).write_text("different")
                    with self.assertRaisesRegex(ValueError, "input mismatch"):
                        bind(folder, folder)
                    (folder / name).write_text(name)


if __name__ == "__main__":
    unittest.main()
