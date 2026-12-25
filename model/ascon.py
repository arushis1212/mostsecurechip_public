"""Ascon-p[12], Ascon-XOF128 and Ascon-CXOF128 (NIST SP 800-232), written for clarity.

Independent of the RTL. Words are little-endian 64-bit integers, as in SP 800-232.
"""
MASK = (1 << 64) - 1
RATE = 8
ROUND_CONSTANTS = tuple(0xF0 - i * 0x0F for i in range(12))
IV_XOF128 = 0x0000080000CC0003
IV_CXOF128 = 0x0000080000CC0004
ROTATIONS = ((19, 28), (61, 39), (1, 6), (10, 17), (7, 41))


def ror(x, n):
    return ((x >> n) | (x << (64 - n))) & MASK


def round_p(s, c):
    x0, x1, x2, x3, x4 = s
    x2 ^= c
    x0, x4, x2 = x0 ^ x4, x4 ^ x3, x2 ^ x1
    t = [x0, x1, x2, x3, x4]
    y = [t[i] ^ ((t[(i + 1) % 5] ^ MASK) & t[(i + 2) % 5]) for i in range(5)]
    y = [y[0] ^ y[4], y[1] ^ y[0], y[2] ^ MASK, y[3] ^ y[2], y[4]]
    return tuple(w ^ ror(w, a) ^ ror(w, b) for w, (a, b) in zip(y, ROTATIONS))


def permute(s):
    for c in ROUND_CONSTANTS:
        s = round_p(s, c)
    return s


def _absorb(s, data):
    padded = data + b"\x01" + bytes(-(len(data) + 1) % RATE)
    for i in range(0, len(padded), RATE):
        s = permute((s[0] ^ int.from_bytes(padded[i:i + RATE], "little"),) + tuple(s[1:]))
    return s


def _squeeze(s, n):
    out = s[0].to_bytes(8, "little")
    while len(out) < n:
        s = permute(s)
        out += s[0].to_bytes(8, "little")
    return out[:n]


def xof128(message, n):
    return _squeeze(_absorb(permute((IV_XOF128, 0, 0, 0, 0)), message), n)


def cxof128(message, n, custom=b""):
    if len(custom) > 256:
        raise ValueError("customization string is limited to 2048 bits")
    s = permute((IV_CXOF128, 0, 0, 0, 0))
    s = permute((s[0] ^ (8 * len(custom)),) + tuple(s[1:]))
    return _squeeze(_absorb(_absorb(s, custom), message), n)
