"""Encrypt one message on the routed crypto SoC and verify the SRAM record."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

DEMO_DIR = Path(__file__).resolve().parent
ROOT = DEMO_DIR.parents[2]
DEFAULT_MESSAGE = "Subject: Crypto SoC check\n\nThis is one end-to-end test message."
SLOT = 1
AAD = b"ECE9433/target_pro/software-demo/v1" + bytes([SLOT])
DEMO_KEY = bytes(range(32))
RECORD_WORDS = 72


def word_array(name, data):
    padded = data + bytes(-len(data) % 4)
    words = (int.from_bytes(padded[offset:offset + 4], "big")
             for offset in range(0, len(padded), 4))
    return f"static const uint32_t {name}[] = {{" + ", ".join(f"0x{word:08x}u" for word in words) + "};\n"


def verify_record(path, message, nonce):
    words = path.read_text(encoding="ascii").splitlines()
    if len(words) != RECORD_WORDS:
        raise ValueError(f"Expected {RECORD_WORDS} SRAM words, received {len(words)}")
    record = b"".join(int(word, 16).to_bytes(4, "little") for word in words)
    sealed_size = int.from_bytes(record[:4], "little")
    if sealed_size != len(message) + 16 or record[4:16] != nonce or any(record[16 + sealed_size:]):
        raise ValueError("Unexpected SRAM record length, nonce or zero padding")
    sealed = record[16:16 + sealed_size]
    cipher = AESGCM(DEMO_KEY)
    recovered = cipher.decrypt(nonce, sealed, AAD)
    if recovered != message:
        raise ValueError("Recovered plaintext did not match the input")
    tampered = sealed[:-1] + bytes([sealed[-1] ^ 1])
    try:
        cipher.decrypt(nonce, tampered, AAD)
    except InvalidTag:
        pass
    else:
        raise ValueError("Authentication accepted a modified tag")
    return {
        "input_message": message.decode("utf-8"),
        "recovered_message": recovered.decode("utf-8"),
        "plaintext_bytes": len(message),
        "sram_slot": SLOT,
        "sram_words_read": RECORD_WORDS,
        "nonce_hex": nonce.hex(),
        "ciphertext_hex": sealed[:-16].hex(),
        "tag_hex": sealed[-16:].hex(),
        "authenticated_decryption": True,
        "altered_tag_rejected": True,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--message", default=DEFAULT_MESSAGE)
    parser.add_argument("--netlist", type=Path, default=ROOT / "release/crypto_soc/artifacts/filled_cells.v")
    args = parser.parse_args()
    message = args.message.encode("utf-8")
    if not 1 <= len(message) <= 256:
        parser.error("The message must have 1–256 UTF-8 bytes")

    riscv_prefix = os.environ.get("RISCV_PREFIX")
    if not riscv_prefix:
        gcc = shutil.which("riscv64-unknown-elf-gcc") or shutil.which("riscv32-unknown-elf-gcc")
        if not gcc:
            candidates = sorted(Path("/eda/xilinx").glob("*/gnu/riscv/lin/bin/riscv64-unknown-elf-gcc"))
            if not candidates:
                parser.error("Set RISCV_PREFIX to an RV32I-capable GCC cross toolchain prefix")
            gcc = str(candidates[-1])
        riscv_prefix = gcc.removesuffix("gcc")

    netlist = args.netlist.resolve(strict=True)
    cell_model = Path(os.environ.get(
        "CELL_VERILOG", "/ip/tsmc/tsmc16adfp/stdcell/VERILOG/N16ADFP_StdCell.v")).resolve(strict=True)
    sram_model = Path(os.environ.get(
        "SRAM_VERILOG", "/ip/tsmc/tsmc16adfp/sram/VERILOG/N16ADFP_SRAM_100a.v")).resolve(strict=True)
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="soc-one-message-", dir=build))
    print(f"Build outputs: {work}", flush=True)

    # A public fixture key and message-dependent nonce keep demonstrations reproducible.
    nonce = hashlib.sha256(b"crypto-soc-one-message:" + message).digest()[:12]
    header = f"#define SLOT {SLOT}u\n#define MESSAGE_LENGTH {len(message)}u\n"
    (work / "message.h").write_text(header + word_array("configuration", DEMO_KEY + nonce)
                                    + word_array("plaintext", message), encoding="ascii")

    firmware_dir = ROOT / "software/soc"
    subprocess.run([
        riscv_prefix + "gcc", "-march=rv32i", "-mabi=ilp32", "-mno-relax", "-msmall-data-limit=0",
        "-Os", "-Wall", "-Wextra", "-Werror", "-ffreestanding", "-nostdlib", "-I.",
        f"-Wl,--build-id=none,--no-relax,-T,{firmware_dir / 'link.ld'}",
        "-o", "firmware.elf", firmware_dir / "start.S", DEMO_DIR / "firmware.c",
    ], cwd=work, check=True)
    subprocess.run([riscv_prefix + "objcopy", "-O", "binary", "firmware.elf", "firmware.bin"],
                   cwd=work, check=True)
    subprocess.run([sys.executable, firmware_dir / "gen_firmware_data.py", "memh", "firmware.bin", "firmware.hex"],
                   cwd=work, check=True)

    subprocess.run([
        "vcs", "-full64", "-sverilog", "-timescale=1ns/1ps", "+notimingcheck",
        "-top", "tb_crypto_soc_top", netlist, ROOT / "tb/tb_crypto_soc_top.sv",
        cell_model, sram_model, "-o", "simv", "-l", "compile.log",
    ], cwd=work, check=True)
    subprocess.run([
        str(work / "simv"), "+FIRMWARE=firmware.hex", "+AES_RECORD=sram_words.hex", "-l", "simulation.log",
    ], cwd=work, check=True)
    log = (work / "simulation.log").read_text(encoding="utf-8")
    if log.splitlines().count("CRYPTO_SOC_PASS") != 1:
        raise RuntimeError("VCS did not report exactly one successful firmware boot")
    result = verify_record(work / "sram_words.hex", message, nonce)
    output = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    (work / "result.json").write_text(output, encoding="utf-8")
    print(output, end="")


if __name__ == "__main__":
    main()
