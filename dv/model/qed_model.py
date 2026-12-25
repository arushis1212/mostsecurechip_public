"""QED-1 device model and frame codec. Uses the verified model/ascon.py."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "model"))
from ascon import cxof128

OP = dict(STATUS=0x6969, PROV=0x6699, EXTEND=0x5A5A, ATTEST=0x55AA, DERIVE=0x3C3C, RATCHET=0x33CC, KILL=0x0FF0)
ST_OK, ST_REFUSED, ST_BADFRAME, ST_DEAD = 0xA5A5, 0xC3C3, 0x9999, 0xF00F
EMPTY, OPER, DEAD = 0x5AA5, 0x3CC3, 0x6996
ZERO32, ZERO64 = bytes(32), bytes(64)
MAX_ATTEST, MAX_DERIVE, LAST_EPOCH = 256, 4096, 65535


def F(label, key, x):
    assert len(label) == 7 and len(key) == 32 and len(x) == 64
    return cxof128(key + x, 32, label)


def crc32(data):
    c = 0xFFFFFFFF
    for byte in data:
        for i in range(7, -1, -1):
            feedback = (c >> 31) ^ (byte >> i & 1)
            c = ((c << 1) & 0xFFFFFFFF) ^ (0x04C11DB7 if feedback else 0)
    return c


def encode_request(op, salt, payload):
    body = op.to_bytes(2, "big") + salt + payload
    return body + crc32(body).to_bytes(4, "big")


def encode_response(status, payload):
    body = status.to_bytes(2, "big") + payload
    return body + crc32(body).to_bytes(4, "big")


def key_share1_wire(k1):
    return bytes(k1[8 * (i // 8) + (i % 8 + 1) % 8] for i in range(32))


def key_share1_unwire(wire):
    return bytes(wire[8 * (i // 8) + (i % 8 + 7) % 8] for i in range(32))


class Chip:
    """Architectural state only. RNG is assumed ready; raw entropy bytes are reported as zero."""

    def __init__(self):
        self.lc, self.epoch, self.actr, self.dctr = EMPTY, 0, 0, 0
        self.ka = self.ks = self.pcr = ZERO32

    def info(self):
        counters = b"".join(v.to_bytes(2, "little") for v in (self.lc, self.epoch, self.actr, self.dctr))
        return counters + b"QED1" + b"\x01\0\0\0"

    def allowed(self, name):
        oper = self.lc == OPER
        return {"STATUS": True, "KILL": True, "PROV": self.lc == EMPTY, "EXTEND": oper,
                "ATTEST": oper and self.actr < MAX_ATTEST, "DERIVE": oper and self.dctr < MAX_DERIVE,
                "RATCHET": oper and self.epoch < LAST_EPOCH}.get(name, False)

    def cmd(self, frame_ok, op, payload):
        if self.lc == DEAD:
            return ST_DEAD, ZERO64
        if not frame_ok:
            return ST_BADFRAME, ZERO64
        name = next((k for k, v in OP.items() if v == op), None)
        if not self.allowed(name):
            return ST_REFUSED, ZERO64
        if name == "KILL":
            self.__init__()
            self.lc = DEAD
            return ST_DEAD, ZERO64
        out = getattr(self, "_" + name.lower())(payload)
        return ST_OK, out + self.info() + bytes(16)

    def _status(self, _):
        return self.pcr

    def _prov(self, p):
        root = bytes(a ^ b for a, b in zip(p[:32], key_share1_unwire(p[32:])))
        self.lc = OPER
        self.ka, self.ks = F(b"QED1KA0", root, ZERO64), F(b"QED1KS0", root, ZERO64)
        return F(b"QED1KCV", root, ZERO64)

    def _extend(self, p):
        self.pcr = F(b"QED1PCR", ZERO32, self.pcr + p[:32])
        return self.pcr

    def _attest(self, p):
        self.actr += 1
        w = F(b"QED1VID", self.ka, p[:16] + bytes(48))
        w = F(b"QED1AOP", w, self.info()[:8] + bytes(56))
        return F(b"QED1TAG", w, self.pcr + p[16:48])

    def _derive(self, p):
        self.dctr += 1
        w = F(b"QED1CTX", self.ks, p[:16] + bytes(48))
        w = F(b"QED1DIN", w, p[16:48] + ZERO32)
        return F(b"QED1DRV", w, self.pcr + ZERO32)

    def _ratchet(self, _):
        self.epoch, self.actr = self.epoch + 1, 0
        self.ka = F(b"QED1RAT", self.ka, ZERO64)
        return ZERO32
