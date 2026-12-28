"""Write notes as a Standard MIDI File."""

import io
from collections import defaultdict

import mido

from clipsmith.amt import DRUMS, Note

# At 120 BPM a beat is 500 ms, so one tick is 1 ms and the model's 10 ms steps stay exact.
TICKS_PER_BEAT = 500
TICKS_PER_STEP = 10
TEMPO = 500_000
VELOCITY = 90  # the model has no velocity
DRUM_CHANNEL = 9
MELODIC_CHANNELS = [c for c in range(16) if c != DRUM_CHANNEL]


class MidiError(Exception):
    pass


def to_midi(notes: list[Note]) -> bytes:
    by_instrument = defaultdict(list)
    for note in notes:
        by_instrument[note.instrument].append(note)
    melodic = sorted(i for i in by_instrument if i != DRUMS)
    if len(melodic) > len(MELODIC_CHANNELS):
        raise MidiError(f"{len(melodic)} melodic instruments, but MIDI has room for {len(MELODIC_CHANNELS)}")
    channels = dict(zip(melodic, MELODIC_CHANNELS)) | {DRUMS: DRUM_CHANNEL}

    midi = mido.MidiFile(type=1, ticks_per_beat=TICKS_PER_BEAT)
    midi.tracks.append(mido.MidiTrack([mido.MetaMessage("set_tempo", tempo=TEMPO)]))
    for instrument in sorted(by_instrument):
        midi.tracks.append(_track(instrument, channels[instrument], by_instrument[instrument]))
    buffer = io.BytesIO()
    midi.save(file=buffer)
    return buffer.getvalue()


def _track(instrument: int, channel: int, notes: list[Note]) -> mido.MidiTrack:
    is_drums = instrument == DRUMS
    track = mido.MidiTrack([
        mido.MetaMessage("track_name", name="Drums" if is_drums else f"GM {instrument + 1}"),
        mido.Message("program_change", channel=channel, program=0 if is_drums else instrument),
    ])
    events = []
    for start, end, pitch in _without_overlaps(notes):
        events.append((start, 1, "note_on", pitch))
        events.append((end, 0, "note_off", pitch))  # sorts before a note_on at the same time
    now = 0
    for step, _, kind, pitch in sorted(events):
        velocity = VELOCITY if kind == "note_on" else 0
        delta = (step - now) * TICKS_PER_STEP
        track.append(mido.Message(kind, channel=channel, note=pitch, velocity=velocity, time=delta))
        now = step
    return track


def _without_overlaps(notes: list[Note]):
    """MIDI can't hold one pitch twice on a channel, so a repeat ends the earlier note."""
    by_pitch = defaultdict(dict)
    for note in notes:
        ends = by_pitch[note.pitch]
        ends[note.onset] = max(ends.get(note.onset, 0), note.onset + note.duration)
    for pitch, ends in by_pitch.items():
        onsets = sorted(ends)
        for onset, following in zip(onsets, onsets[1:] + [None]):
            yield onset, ends[onset] if following is None else min(ends[onset], following), pitch
