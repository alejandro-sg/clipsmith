"""Stand-in for the parts of Live that the helper uses. Run it with a socket path to try the app without Live."""

import sys
import time
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).parent.parent / "live" / "Clipsmith"))
from bridge import Bridge  # noqa: E402


class Clip:
    def __init__(self, length, start=0.0):
        self.length, self.start_time, self.notes = length, start, []

    @property
    def end_time(self):
        return self.start_time + self.length

    def add_new_notes(self, notes):
        self.notes += notes


class Slot:
    clip = None

    @property
    def has_clip(self):
        return self.clip is not None

    def create_clip(self, length):
        if self.clip:
            raise RuntimeError("slot is full")
        self.clip = Clip(length)

    def delete_clip(self):
        self.clip = None


class Track:
    is_foldable = is_frozen = False

    def __init__(self, name, scenes, midi=True):
        self.name, self.has_midi_input = name, midi
        self.clip_slots = [Slot() for _ in range(scenes)]
        self.arrangement_clips = []

    def duplicate_clip_to_arrangement(self, clip, start):
        copy = Clip(clip.length, start)
        copy.__dict__.update({k: v for k, v in clip.__dict__.items() if k != "start_time"})
        self.arrangement_clips.append(copy)


class Song:
    tempo, signature_numerator, signature_denominator, current_song_time = 97.0, 4, 4, 0.0

    def __init__(self):
        self.scenes = [object(), object()]
        self.tracks = [Track("707 Core Kit", 2), Track("Guitar", 2, midi=False)]
        self.master = Track("Master", 0, midi=False)
        self.view = SimpleNamespace(selected_track=self.tracks[0], selected_scene=self.scenes[0])
        self.undo = []

    def begin_undo_step(self):
        self.undo.append("begin")

    def end_undo_step(self):
        self.undo.append("end")

    def create_midi_track(self, index):
        self.tracks.append(Track("MIDI", len(self.scenes)))

    def create_scene(self, index):
        self.scenes.append(object())
        for track in self.tracks:
            track.clip_slots.append(Slot())

    def delete_scene(self, index):
        del self.scenes[index]
        for track in self.tracks:
            del track.clip_slots[index]


def bridge(song, path, arrangement=True, log=print):
    app = SimpleNamespace(view=SimpleNamespace(is_view_visible=lambda name: arrangement and name == "Arranger"))
    return Bridge(lambda: song, lambda: app, lambda **note: SimpleNamespace(**note), str(path), log)


if __name__ == "__main__":
    live = bridge(Song(), sys.argv[1])
    end = time.time() + 300
    while time.time() < end:
        live.poll()
        time.sleep(0.05)
