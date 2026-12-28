import io
import unittest

import mido

from clipsmith.amt import Note
from clipsmith.midi import MidiError, to_midi


def parse(notes):
    """Absolute (start, end, channel, pitch) in ticks. Fails on an unpaired note."""
    out = []
    for track in mido.MidiFile(file=io.BytesIO(to_midi(notes))).tracks:
        now, on = 0, {}
        for m in track:
            now += m.time
            if m.type == "note_on":
                assert (m.channel, m.note) not in on, "note restarted while sounding"
                on[m.channel, m.note] = now
            elif m.type == "note_off":
                out.append((on.pop((m.channel, m.note)), now, m.channel, m.note))
        assert not on, "note never ends"
    return sorted(out)


class MidiTest(unittest.TestCase):
    def test_timing_is_exact(self):
        mid = mido.MidiFile(file=io.BytesIO(to_midi([Note(100, 50, 0, 60)])))
        self.assertEqual(mid.ticks_per_beat, 500)
        self.assertAlmostEqual(mid.length, 1.5)
        self.assertEqual(parse([Note(100, 50, 0, 60)]), [(1000, 1500, 0, 60)])

    def test_drums_on_channel_ten_and_programs(self):
        notes = [Note(0, 5, i, 60) for i in range(15)] + [Note(0, 5, 128, 36)]
        mid = mido.MidiFile(file=io.BytesIO(to_midi(notes)))
        programs = {m.program: m.channel for t in mid.tracks if t.name != "Drums" for m in t if m.type == "program_change"}
        self.assertEqual(sorted(programs), list(range(15)))
        self.assertNotIn(9, programs.values())
        self.assertEqual(len(set(programs.values())), 15)
        self.assertIn((0, 50, 9, 36), parse(notes))

    def test_too_many_instruments(self):
        with self.assertRaises(MidiError):
            to_midi([Note(0, 5, i, 60) for i in range(16)])

    def test_repeated_pitch_ends_before_it_restarts(self):
        self.assertEqual(parse([Note(0, 100, 0, 60), Note(50, 10, 0, 60)]), [(0, 500, 0, 60), (500, 600, 0, 60)])

    def test_duplicate_onset_keeps_longest(self):
        self.assertEqual(parse([Note(0, 9, 0, 60), Note(0, 20, 0, 60)]), [(0, 200, 0, 60)])

    def test_unsorted_input(self):
        self.assertEqual(parse([Note(9, 1, 0, 62), Note(0, 1, 0, 60)]), [(0, 10, 0, 60), (90, 100, 0, 62)])
