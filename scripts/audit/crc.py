#!/usr/bin/env python3
"""T14. Certify the distribution of the receive checksum for a valid PROV."""
import argparse
import json
from pathlib import Path

from netlist import require, AuditError


def rank(rows):
    basis = {}
    for v in rows:
        while v:
            pivot = v.bit_length()
            if pivot not in basis:
                basis[pivot] = v
                break
            v ^= basis[pivot]
    return len(basis)


def checksum_step(state, bit):
    feedback = state[31] ^ bit
    shifted = [0] + state[:-1]
    return [v ^ feedback if (0x04C11DB7 >> i) & 1 else v for i, v in enumerate(shifted)]


def check_order(top):
    # Derive the actual byte order from the SPI and copy net aliases.
    nets = top["netnames"]
    rx = nets["u_spi.rx_pl"]["bits"]
    payload = nets["pl"]["bits"]
    require(len(set(rx)) == len(rx) == 512 and
            payload == [rx[8 * (63 - i//8) + i%8] for i in range(512)],
            "unexpected SPI payload order")
    expected = [64 * (i//64) + (i + 8) % 64 for i in range(256)]
    for c in "ab":
        prefix = f"u_{c}.u_dp."
        require(nets[prefix + "payload_i"]["bits"] == payload, "copy payload mismatch")
        unrotated = nets[prefix + "root_share1"]["bits"]
        require(len(unrotated) == 256 and
                [unrotated.index(b) for b in payload[256:]] == expected,
                "share order mismatch")
    return expected


def certify(order, uniform=True):
    # Low columns are independent provisioning mask bits. High columns
    # are key bits. Fixed headers, initial values and salt add constants.
    mask = (1 << 256) - 1 if uniform else 0
    first = [(1 << i) | (1 << (256 + i)) for i in range(256)]
    second = [1 << i for i in order]
    wire = first + second
    state = [0] * 32
    joint = []
    for index in range(512):
        bit = wire[index ^ 7]  # MSB first within each byte
        rows = state + [bit]
        dimensions = rank([r & mask for r in rows])
        # Adding the key columns must leave the image unchanged.
        require(dimensions == rank(rows), f"independence check failed at bit {index}")
        joint.append(dimensions)
        state = checksum_step(state, bit)
    final = rank([r & mask for r in state])
    require(final == rank(state) == 32 and min(joint[256:]) == 33, "unexpected CRC rank")
    # The transmitted checksum is a function of this final value.
    return dict(payload_positions=len(joint), min_second_share_rank=min(joint[256:]),
                final_rank=final, scope="one position at a time, uniform independent mask")


def audit(folder):
    module = json.loads((folder / "topflat.json").read_bytes())["modules"]["qed_top"]
    order = check_order(module)
    result = certify(order)
    try:
        certify(order, uniform=False)
    except AuditError:
        result["fixed_mask_control_rejected"] = True
    else:
        raise AuditError("fixed mask control was accepted")
    # Rotation is a separate wiring contract. The rank test alone cannot
    # distinguish all byte permutations.
    nets = module["netnames"]
    nets["u_a.u_dp.root_share1"]["bits"] = nets["pl"]["bits"][256:]
    try:
        check_order(module)
    except AuditError:
        result["unrotated_wiring_rejected"] = True
    else:
        raise AuditError("unrotated wiring was accepted")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, nargs="?", default=Path("build/synth"))
    print(json.dumps(audit(parser.parse_args().folder), indent=2))
