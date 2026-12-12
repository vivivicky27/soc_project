"""Generate deterministic AES-256-GCM core and SRAM integration vectors."""

import argparse
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from demo import AAD
from sram_demo import SLOT_BYTES, WORD_BYTES

BLOCK_BYTES = 16
TAG_BYTES = 16
ZERO_KNOWN_ANSWERS = {
    0: bytes.fromhex("530f8afbc74536b9a963b4f1c4cb738b"),
    16: bytes.fromhex("cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919"),
}


def sample(seed, length):
    return bytes((seed + 37 * index + 11 * index * index) & 0xFF for index in range(length))


def chunks(data, width, pad):
    for offset in range(0, len(data), width):
        yield data[offset:offset + width].ljust(width, pad)


def write_core_vectors(path):
    zero_key, zero_nonce = bytes(32), bytes(12)
    cases = [(zero_key, zero_nonce, b"", bytes(length)) for length in ZERO_KNOWN_ANSWERS]
    sizes = ((7, 0), (3, 5), (16, 16), (17, 17), (64, 256))
    for index, (aad_length, message_length) in enumerate(sizes):
        cases.append((sample(23 + index, 32), sample(91 + index, 12),
                      sample(157 - index, aad_length), sample(47 + index, message_length)))

    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii") as vectors:
        vectors.write(f"{len(cases)}\n")
        for key, nonce, aad, message in cases:
            sealed = AESGCM(key).encrypt(nonce, message, aad)
            if key == zero_key and sealed != ZERO_KNOWN_ANSWERS[len(message)]:
                raise ValueError("AES-256-GCM oracle failed an all-zero known answer")
            ciphertext, tag = sealed[:-TAG_BYTES], sealed[-TAG_BYTES:]
            vectors.write(f"{len(aad)} {len(message)} {key.hex()} {nonce.hex()} {tag.hex()}\n")
            for block in chunks(aad, BLOCK_BYTES, b"\xa7"):
                vectors.write(f"{block.hex()}\n")
            for plain, cipher in zip(chunks(message, BLOCK_BYTES, b"\x59"),
                                     chunks(ciphertext, BLOCK_BYTES, b"\0")):
                vectors.write(f"{plain.hex()} {cipher.hex()}\n")


def write_sram_vectors(path):
    cases = ((0, 0), (1, 5), (2, 16), (3, 17), (1, 256), (2, 2), (3, 15))
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii") as vectors:
        vectors.write(f"{len(cases)}\n")
        for index, (slot, length) in enumerate(cases):
            key = sample(61 + index, 32)
            nonce = sample(131 + index, 12)
            message = sample(179 + index, length)
            sealed = AESGCM(key).encrypt(nonce, message, AAD + bytes([slot]))
            record = len(sealed).to_bytes(WORD_BYTES, "little") + nonce + sealed
            record = record.ljust(SLOT_BYTES, b"\0")
            vectors.write(f"{slot} {length} {key.hex()} {nonce.hex()}\n")
            for word in chunks(message, WORD_BYTES, b"\xa9"):
                vectors.write(f"{word.hex()}\n")
            for word in chunks(record, WORD_BYTES, b"\0"):
                vectors.write(f"{int.from_bytes(word, 'little'):08x}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("core_vectors", type=Path)
    parser.add_argument("sram_vectors", type=Path)
    args = parser.parse_args()
    write_core_vectors(args.core_vectors)
    write_sram_vectors(args.sram_vectors)


if __name__ == "__main__":
    main()
