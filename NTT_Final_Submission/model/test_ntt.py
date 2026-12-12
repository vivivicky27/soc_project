import random
import unittest

from ntt import Q, butterfly, forward_ntt, bit_reverse_7, inverse_ntt


class SoftwareTests(unittest.TestCase):
    def test_butterfly_and_validation(self):
        self.assertEqual(butterfly(10, 4, 3), (22, 3327))
        for args in ((-1, 0, 0), (0, 3329, 0), (0, 0, 4095)):
            with self.assertRaises(ValueError):
                butterfly(*args)
        with self.assertRaises(TypeError):
            butterfly(True, 0, 0)
        for coeffs in ([0] * 255, [0] * 257, [Q] * 256):
            with self.assertRaises(ValueError):
                forward_ntt(coeffs)

    def test_ntt_against_direct_mathematical_definition(self):
        # Independent O(n^2) evaluation of the even/odd coefficient polynomials
        # at roots of y^128 + 1; no butterfly algorithm used here.
        rng = random.Random(203)
        coefficients = [rng.randrange(Q) for _ in range(256)]
        expected = []
        for i in range(128):
            root = pow(17, 2 * bit_reverse_7(i) + 1, Q)
            for parity in (0, 1):
                expected.append(sum(coefficients[2*j + parity] * pow(root, j, Q)
                                    for j in range(128)) % Q)
        self.assertEqual(forward_ntt(coefficients), expected)

    def test_round_trip(self):
        rng = random.Random(9433)
        for values in ([0] * 256, [Q - 1] * 256, list(range(256)),
                       [rng.randrange(Q) for _ in range(256)]):
            self.assertEqual(inverse_ntt(forward_ntt(values)), values)
