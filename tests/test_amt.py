import unittest

from clipsmith.amt import DecodeError, Note, decode

T, D, N = 128256, 128256 + 10000, 128256 + 11000
EOS = 128001


def group(onset, duration, instrument, pitch):
    return [T + onset, D + duration, N + instrument * 128 + pitch]


class DecodeTest(unittest.TestCase):
    def test_exact_notes(self):
        tokens = group(0, 57, 27, 55) + group(25, 14, 128, 36)
        self.assertEqual(decode(tokens), ([Note(0, 57, 27, 55), Note(25, 14, 128, 36)], 0))

    def test_highest_ids(self):
        self.assertEqual(decode(group(9999, 999, 128, 127))[0], [Note(9999, 999, 128, 127)])

    def test_stops_at_end_token(self):
        self.assertEqual(len(decode(group(0, 5, 0, 60) + [EOS] + group(9, 5, 0, 61))[0]), 1)

    def test_drops_cut_off_group(self):
        self.assertEqual(decode(group(0, 5, 0, 60) + group(9, 5, 0, 61)[:2]), ([Note(0, 5, 0, 60)], 0))

    def test_zero_duration_becomes_audible(self):
        self.assertEqual(decode(group(0, 0, 0, 60))[0][0].duration, 1)

    def test_skips_and_counts_malformed(self):
        good = [t for i in range(20) for t in group(i, 5, 0, 60)]
        notes, bad = decode(good + [T, T, N])
        self.assertEqual((len(notes), bad), (20, 1))

    def test_too_many_malformed(self):
        with self.assertRaisesRegex(DecodeError, "malformed"):
            decode(group(0, 5, 0, 60) + [T, T, N])

    def test_no_notes(self):
        for tokens in ([], [EOS], [T, D], [5, 6, 7], [T, D, N + 129 * 128]):
            with self.subTest(tokens), self.assertRaises(DecodeError):
                decode(tokens)
