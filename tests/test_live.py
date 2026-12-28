import json
import os
import socket
import tempfile
import time
import unittest
from pathlib import Path

from tests.fake_live import Clip, Song, bridge

NOTES = [[36, 0, 0.5, 100], [38, 1, 0.25, 90]]


class LiveTest(unittest.TestCase):
    def start(self, arrangement=True):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path, self.song = Path(tmp.name) / "a" / "live.sock", Song()
        self.live = bridge(self.song, self.path, arrangement, log=lambda text: None)
        self.addCleanup(self.live.close)
        self.track = self.song.tracks[0]

    def ask(self, data):
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(str(self.path))
            s.sendall(data if isinstance(data, bytes) else json.dumps(data).encode() + b"\n")
            self.live.poll()
            s.settimeout(1)
            return json.loads(s.makefile().readline() or "null")

    def send(self, **extra):
        return self.ask({"do": "send", "until": time.time() + 2, "name": "Indie rock drums, fast", "color": 0xF28C69,
                         "beats": 16, "meter": [4, 4], "notes": NOTES, **extra})

    def test_state_and_permissions(self):
        self.start()
        self.assertEqual(self.ask({"do": "state"}), {"version": 1, "tempo": 97.0, "meter": [4, 4], "track": "707 Core Kit"})
        self.assertEqual(os.stat(self.path).st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(self.path.parent).st_mode & 0o777, 0o700)

    def test_arrangement_goes_at_the_next_bar_and_past_other_clips(self):
        self.start()
        self.song.current_song_time = 4.5
        old = Clip(8, 20.0)
        self.track.arrangement_clips.append(old)
        self.assertEqual(self.send(), {"track": "707 Core Kit", "new": False, "place": "bar 8"})
        new = self.track.arrangement_clips[1]
        self.assertEqual((new.start_time, new.length, new.name, len(new.notes)), (28, 16, "Indie rock drums, fast", 2))
        self.assertEqual((old.start_time, old.length), (20, 8))
        self.assertFalse(any(s.has_clip for s in self.track.clip_slots))
        self.assertEqual(self.song.undo, ["begin", "end"])

    def test_arrangement_with_every_slot_full(self):
        self.start()
        for slot in self.track.clip_slots:
            slot.create_clip(4)
        self.assertEqual(self.send()["place"], "bar 1")
        self.assertEqual((len(self.song.scenes), len(self.track.clip_slots)), (2, 2))
        self.assertTrue(all(s.has_clip for s in self.track.clip_slots))

    def test_session_uses_empty_slots_then_adds_a_scene(self):
        self.start(arrangement=False)
        self.assertEqual([self.send()["place"] for _ in range(3)], ["slot 1", "slot 2", "slot 3"])
        self.assertEqual(len(self.song.scenes), 3)

    def test_other_tracks_get_a_new_midi_track(self):
        self.start()
        for track in (self.song.tracks[1], self.song.master):
            self.song.view.selected_track = track
            self.assertIsNone(self.ask({"do": "state"})["track"])
            self.assertEqual(self.send(), {"track": "Indie rock drums", "new": True, "place": "bar 1"})
        self.assertEqual(self.song.tracks[1].arrangement_clips, [])

    def test_bad_and_late_requests_change_nothing(self):
        self.start()
        for bad in (b"junk\n", b"[]\n", {"do": "quit"}, {"do": "send"}):
            self.assertIn("error", self.ask(bad))
        self.assertIn("error", self.send(until=time.time() - 1))
        self.assertEqual(self.track.arrangement_clips, [])

    def test_waiting_clients_never_block_live(self):
        self.start()
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(str(self.path))
            s.sendall(b'{"do": ')
            began = time.time()
            self.live.poll()
            self.assertLess(time.time() - began, 0.05)
            s.sendall(b'"state"}\n')
            self.live.poll()
            self.assertEqual(json.loads(s.makefile().readline())["tempo"], 97)

    def test_only_a_socket_is_replaced(self):
        self.start()
        self.live.close()
        self.path.write_text("mine")
        with self.assertRaises(OSError):
            bridge(self.song, self.path)
        self.assertEqual(self.path.read_text(), "mine")
        self.path.unlink()
        self.live = bridge(self.song, self.path)
