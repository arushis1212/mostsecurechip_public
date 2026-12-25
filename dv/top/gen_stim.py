#!/usr/bin/env python3
"""Write dv/top/stim.txt: the spec section 9 sequence, then seeded random sessions.

Line: request_hex bits response_hex mask_raw. bits = 0 means "reset the chip first".
mask_raw = 1 when the response carries raw entropy bytes the model cannot predict.
Before writing, the section 9 responses are checked against the CRCs printed in docs/SPEC.md.
"""
import random, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "model"))
from qed_model import EMPTY, OP, ST_OK, ST_REFUSED, Chip, crc32, encode_request, encode_response, key_share1_wire

SPEC_CRCS = ["3a96f883", "9c986f21", "a6690875", "b00cad15", "580e5c27", "0454700c", "34cd72bc", "aa20943d"]
SESSIONS, COMMANDS = 16, 64
RESET = f"{0:0172x} 0 {0:0140x} 0"


def spec_sequence():
    root = bytes(range(32))
    k1 = bytes((7 * i + 3) % 256 for i in range(32))
    k0 = bytes(a ^ b for a, b in zip(root, k1))
    pad = bytes(16)
    att = bytes(range(0x40, 0x50)) + b"\x22" * 32 + pad
    der = bytes(range(0x60, 0x70)) + b"\x33" * 32 + pad
    steps = [("PROV", k0 + key_share1_wire(k1)), ("EXTEND", b"\x11" * 32 + bytes(32)), ("ATTEST", att), ("DERIVE", der),
             ("RATCHET", bytes(64)), ("ATTEST", att), ("STATUS", bytes(64)), ("KILL", bytes(64))]
    return [(n, bytes(16), p, None) for n, p in steps]


def random_session(rng):
    rb = lambda n: bytes(rng.getrandbits(8) for _ in range(n))
    names = ["STATUS", "ATTEST", "PROV", "PROV"] + rng.choices(
        ["STATUS", "ATTEST", "EXTEND", "DERIVE", "RATCHET", "PROV", "BADCRC", "ILLEGAL", "SHORT"], k=COMMANDS) + ["KILL", "STATUS", "PROV"]
    return [(n, rb(16), rb(64), rng) for n in names]


def lines(session):
    chip = Chip()
    yield RESET
    for name, salt, payload, rng in session:
        op, bits, ok = OP.get(name, OP["STATUS"]), 688, True
        if name == "ILLEGAL":
            op = 0x0F0F
        req = encode_request(op, salt, payload)
        if name == "BADCRC":
            req, ok = (int.from_bytes(req, "big") ^ (1 << rng.randrange(688))).to_bytes(86, "big"), False
        if name == "SHORT":
            bits, ok = 687, False
        raw = name == "STATUS" and chip.lc == EMPTY
        yield f"{req.hex()} {bits} {encode_response(*chip.cmd(ok, op, payload)).hex()} {int(raw)}"


def main():
    assert crc32(b"123456789") == 0x0376E6E7
    spec = list(lines(spec_sequence()))
    crcs = [l.split()[2][-8:] for l in spec[1:]]
    assert crcs == SPEC_CRCS, crcs
    # Check the exact acceptance boundary, refusal, and recovery after a ratchet.
    prov, _, attest, _, ratchet, *_ = spec_sequence()
    edge = list(lines([prov] + [attest] * 257 + [ratchet, attest]))
    statuses = [int(line.split()[2][:4], 16) for line in edge[1:]]
    assert statuses == [ST_OK] * 257 + [ST_REFUSED, ST_OK, ST_OK]
    out = spec + edge + [l for seed in range(SESSIONS) for l in lines(random_session(random.Random(seed)))]
    Path(__file__).with_name("stim.txt").write_text("\n".join(out) + "\n")
    print(f"{sum(l != RESET for l in out)} commands in {SESSIONS + 2} sessions")


if __name__ == "__main__":
    main()
