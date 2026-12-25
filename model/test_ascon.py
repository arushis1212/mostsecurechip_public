#!/usr/bin/env python3
"""Checks the reference model against the official Ascon-CXOF128 vectors."""
import re, unittest
from pathlib import Path
import ascon

KAT = Path(__file__).parent / "vectors" / "LWC_CXOF_KAT_128_512.txt"
EXPECTED_VECTORS = 1089


class Ascon(unittest.TestCase):
    def test_official_cxof128_vectors(self):
        recs = re.findall(r"Count = (\d+)\s+Msg = ?(\w*)\s+Z = ?(\w*)\s+MD = ?(\w+)", KAT.read_text())
        self.assertEqual(len(recs), EXPECTED_VECTORS)
        for n, msg, z, md in recs:
            with self.subTest(count=n):
                got = ascon.cxof128(bytes.fromhex(msg), len(md) // 2, bytes.fromhex(z))
                self.assertEqual(got.hex(), md.lower())

    def test_long_customization_rejected(self):
        with self.assertRaises(ValueError):
            ascon.cxof128(b"", 32, bytes(257))


if __name__ == "__main__":
    unittest.main()
