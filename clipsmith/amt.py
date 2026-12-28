"""Decode MIDI-LLM token IDs into notes.

Each note is three tokens: onset, duration, then instrument and pitch together. The ID layout is from
anticipation/vocab.py by John Thickstun (Apache-2.0), commit af37397922665a0fb8d474d7988b0f3755a38d45:
https://github.com/jthickstun/anticipation
"""

from typing import NamedTuple

TEXT_VOCAB = 128256  # MIDI tokens follow Llama 3.2's own vocabulary
MIDI_START = TEXT_VOCAB + 55026
END_OF_TEXT = 128001

MAX_ONSET = 10000  # 10 ms steps
MAX_DURATION = 1000
PITCHES = 128
DRUMS = 128  # instruments 0-127 are General MIDI programs
DURATION_BASE = MAX_ONSET
NOTE_BASE = DURATION_BASE + MAX_DURATION
NOTE_END = NOTE_BASE + PITCHES * (DRUMS + 1)

MAX_MALFORMED = 0.05


class DecodeError(Exception):
    pass


class Note(NamedTuple):
    onset: int  # 10 ms steps
    duration: int
    instrument: int
    pitch: int


def decode(tokens: list[int]) -> tuple[list[Note], int]:
    """Return the notes and how many malformed groups were skipped."""
    if END_OF_TEXT in tokens:
        tokens = tokens[: tokens.index(END_OF_TEXT)]
    notes, malformed = [], 0
    for i in range(0, len(tokens) - 2, 3):
        onset, duration, note = (t - TEXT_VOCAB for t in tokens[i : i + 3])
        if 0 <= onset < MAX_ONSET and DURATION_BASE <= duration < NOTE_BASE and NOTE_BASE <= note < NOTE_END:
            instrument, pitch = divmod(note - NOTE_BASE, PITCHES)
            notes.append(Note(onset, max(1, duration - DURATION_BASE), instrument, pitch))
        else:
            malformed += 1
    if not notes:
        raise DecodeError("the model returned no notes")
    if malformed > MAX_MALFORMED * (len(notes) + malformed):
        raise DecodeError(f"{malformed} of {len(notes) + malformed} note groups were malformed")
    return notes, malformed
