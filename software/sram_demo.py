"""Encrypt four messages, store ciphertext in the RTL SRAM, then decrypt it."""

import argparse
import json
import os
from pathlib import Path

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from demo import AAD, derive_key
from mlkem_adapter import make_mlkem
from rtl_cosim import VcsButterfly

WORD_BYTES = 4
SLOT_BYTES = 288
HEADER_BYTES = 16


class VcsCiphertextStore(VcsButterfly):
    def memory(self, slot, word, *, value=None, expect_error=False):
        op = 3 if value is None else 2
        self.process.stdin.write(f"{op} {slot} {word} {0 if value is None else value}\n")
        self.process.stdin.flush()
        error, data = self.read_response("COSIM_MEMORY")
        if int(error) != expect_error:
            raise RuntimeError(f"Unexpected SRAM status for slot {slot}, word {word}")
        return int(data, 16)

    def write_slot(self, slot, record):
        if len(record) != SLOT_BYTES:
            raise ValueError("Wrong SRAM slot size")
        for offset in range(0, SLOT_BYTES, WORD_BYTES):
            word = int.from_bytes(record[offset:offset + WORD_BYTES], "little")
            self.memory(slot, offset // WORD_BYTES, value=word)

    def read_slot(self, slot):
        return b"".join(self.memory(slot, word).to_bytes(WORD_BYTES, "little")
                        for word in range(SLOT_BYTES // WORD_BYTES))


def encrypt_record(kem, ek, slot, message):
    secret, kem_ciphertext = kem.encaps(ek)
    salt, nonce = os.urandom(32), os.urandom(12)
    aes = AESGCM(derive_key(secret, salt))
    ciphertext = aes.encrypt(nonce, message, AAD + bytes([slot]))
    record = len(ciphertext).to_bytes(WORD_BYTES, "little") + nonce + ciphertext
    if len(record) > SLOT_BYTES:
        raise ValueError("Message exceeds SRAM slot capacity")
    return record.ljust(SLOT_BYTES, b"\0"), (kem_ciphertext, salt)


def decrypt_record(kem, dk, slot, record, metadata):
    kem_ciphertext, salt = metadata
    length = int.from_bytes(record[:WORD_BYTES], "little")
    if not 16 <= length <= SLOT_BYTES - HEADER_BYTES:
        raise ValueError("Invalid SRAM record length")
    nonce = record[WORD_BYTES:HEADER_BYTES]
    ciphertext = record[HEADER_BYTES:HEADER_BYTES + length]
    aes = AESGCM(derive_key(kem.decaps(dk, kem_ciphertext), salt))
    return aes.decrypt(nonce, ciphertext, AAD + bytes([slot]))


def run_demo(backend):
    messages = (b"", b"First encrypted record", "硬件密文存储".encode(), bytes(range(256)))
    # Invalid reads, out-of-range words and incomplete writes cannot expose SRAM.
    backend.memory(0, 0, expect_error=True)
    backend.memory(0, 72, value=0, expect_error=True)
    backend.memory(0, 1, value=0, expect_error=True)
    backend.memory(0, 0, value=0)
    backend.memory(0, 0, expect_error=True)

    kem = make_mlkem(768, backend=backend, inverse_backend=backend.inverse)
    ek, dk = kem.keygen()
    metadata = []
    for slot, message in enumerate(messages):
        record, public_values = encrypt_record(kem, ek, slot, message)
        backend.write_slot(slot, record)
        metadata.append(public_values)

    for slot, expected in enumerate(messages):
        if decrypt_record(kem, dk, slot, backend.read_slot(slot), metadata[slot]) != expected:
            raise RuntimeError(f"Slot {slot} returned the wrong plaintext")

    damaged_slot = 1
    damaged = bytearray(backend.read_slot(damaged_slot))
    tag_end = HEADER_BYTES + int.from_bytes(damaged[:WORD_BYTES], "little")
    damaged[tag_end - 1] ^= 1
    backend.write_slot(damaged_slot, damaged)
    for slot, expected in enumerate(messages):
        try:
            recovered = decrypt_record(kem, dk, slot, backend.read_slot(slot), metadata[slot])
        except InvalidTag:
            if slot != damaged_slot:
                raise
        else:
            if slot == damaged_slot or recovered != expected:
                raise RuntimeError(f"Unexpected decryption result in slot {slot}")

    return {"stored_and_recovered_slots": len(messages),
            "message_lengths": [len(message) for message in messages],
            "bytes_per_slot": SLOT_BYTES,
            "tampered_slot_rejected": damaged_slot,
            "other_slots_still_decrypt": len(messages) - 1,
            "forward_rtl_calls": backend.calls,
            "inverse_rtl_calls": backend.inverse_calls}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator", type=Path)
    args = parser.parse_args()
    with VcsCiphertextStore(args.simulator, bidirectional=True) as backend:
        print(json.dumps(run_demo(backend), indent=2))


if __name__ == "__main__":
    main()
