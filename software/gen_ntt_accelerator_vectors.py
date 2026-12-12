"""Write packed coefficient vectors for the NTT accelerator simulation."""

import argparse
import random
from pathlib import Path

from ntt import N, Q, forward_ntt, inverse_ntt


def pack(even, odd):
    return even | (odd << 12)


def write_vectors(path):
    rng = random.Random(9433)
    impulse = [0] * N
    impulse[-1] = Q - 1
    inputs = (
        [0] * N,
        impulse,
        [0, Q - 1, 1, Q - 2] * (N // 4),
        [rng.randrange(Q) for _ in range(N)],
    )
    transforms = (forward_ntt, inverse_ntt)

    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="ascii") as vectors:
        vectors.write(f"{len(inputs) * len(transforms)}\n")
        for direction, transform in enumerate(transforms):
            for values in inputs:
                expected = transform(values)
                vectors.write(f"{direction}\n")
                for index in range(0, N, 2):
                    input_word = pack(values[index], values[index + 1])
                    output_word = pack(expected[index], expected[index + 1])
                    vectors.write(f"{input_word:06x} {output_word:06x}\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    write_vectors(parser.parse_args().output)
