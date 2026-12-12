"""Convert existing accelerator reference vectors and firmware into simulation inputs."""

import argparse
from pathlib import Path


def words_initializer(words):
    rows = [", ".join(f"0x{word:08x}u" for word in words[index:index + 8])
            for index in range(0, len(words), 8)]
    if not rows:
        return "{0}"
    return "{\n            " + ",\n            ".join(rows) + "\n        }"


def hex_words(lines, count):
    return [int(next(lines), 16) for _ in range(count)]


def aes_vectors(path):
    lines = iter(path.read_text(encoding="ascii").splitlines())
    cases = []
    for _ in range(int(next(lines))):
        slot, length, key, nonce = next(lines).split()
        slot, length = int(slot), int(length)
        if not 0 <= slot < 4 or not 0 <= length <= 256 or len(key) != 64 or len(nonce) != 24:
            raise ValueError("invalid AES vector header")
        configuration = [int(value[index:index + 8], 16)
                         for value in (key, nonce) for index in range(0, len(value), 8)]
        plaintext = hex_words(lines, (length + 3) // 4)
        record = hex_words(lines, 72)
        cases.append(
            f"    {{\n        .slot = {slot}, .length = {length},\n"
            f"        .configuration = {words_initializer(configuration)},\n"
            f"        .plaintext = {words_initializer(plaintext)},\n"
            f"        .record = {words_initializer(record)},\n    }},"
        )
    if not cases or next(lines, None) is not None:
        raise ValueError("invalid AES vector count")
    return "static const struct aes_vector aes_vectors[] = {\n" + "\n".join(cases) + "\n};\n"


def ntt_vectors(path):
    lines = iter(path.read_text(encoding="ascii").splitlines())
    cases = []
    for _ in range(int(next(lines))):
        inverse = int(next(lines))
        if inverse not in (0, 1):
            raise ValueError("invalid NTT direction")
        coefficients, expected = [], []
        for _ in range(128):
            source, result = next(lines).split()
            coefficients.append(int(source, 16))
            expected.append(int(result, 16))
        cases.append(
            f"    {{\n        .inverse = {inverse},\n"
            f"        .coefficients = {words_initializer(coefficients)},\n"
            f"        .expected = {words_initializer(expected)},\n    }},"
        )
    if not cases or next(lines, None) is not None:
        raise ValueError("invalid NTT vector count")
    return "static const struct ntt_vector ntt_vectors[] = {\n" + "\n".join(cases) + "\n};\n"


def write_memh(source, output):
    data = source.read_bytes()
    data += bytes(-len(data) % 4)
    words = (int.from_bytes(data[index:index + 4], "little") for index in range(0, len(data), 4))
    output.write_text("".join(f"{word:08x}\n" for word in words), encoding="ascii")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="mode", required=True)
    vectors = subparsers.add_parser("vectors")
    vectors.add_argument("aes", type=Path)
    vectors.add_argument("ntt", type=Path)
    vectors.add_argument("output", type=Path)
    memh = subparsers.add_parser("memh")
    memh.add_argument("source", type=Path)
    memh.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.mode == "vectors":
        args.output.write_text(aes_vectors(args.aes) + "\n" + ntt_vectors(args.ntt), encoding="ascii")
    else:
        write_memh(args.source, args.output)


if __name__ == "__main__":
    main()
