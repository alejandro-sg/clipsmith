# Mac companion app for Live 11: plan

Status: approved, 2026-12-28. Styles: indie and alt rock, prog rock, dream pop.

## The app

A window that sits above Live. Pick one focus (drums, synth, pad or piano), describe the part, set BPM and bars, and
listen to a few takes. Drag the one you like into Live as a normal, editable MIDI clip.

## How Live 11 shapes it

| Live 11 | So the app |
|---|---|
| A dropped MIDI file is copied into the Set and loses its link to the file | Exports plain `.mid` files. Nothing to install in Live |
| Files can be dropped in from Finder. Dropping from another app isn't documented | Tests this first. The fallback is "Show in Finder" |
| Scale is set per clip, not for the whole song | Has its own key setting |
| Tempo, selected track and clip slots are reachable through AbletonOSC (MIT, beta, Live 11+) | Uses it for "Send to Live", but only as a later, optional step |
| Drum Rack pads show General MIDI drum names. Kits aren't promised to follow them | Exports GM drum notes |

## What the model can do

Measured on this Mac, six takes per prompt. "Usable" means at least 80% of notes within 15 ms of a 16th grid, swing allowed,
within 2% of the requested tempo. Random notes score 37-52%. Small samples, and a score for timing, not for how it sounds.

| Prompt | Usable takes |
|---|---|
| Indie rock drums, 125 BPM | 4 of 6 |
| Dream pop synth, 95 BPM | 4 of 6 |
| Dream pop pad, indie piano, prog synth | 3 of 6 each |
| Prog drums asked for 7/8, 120 BPM | 3 of 6, none clearly in 7/8 |
| Dream pop drums, 95 BPM | 2 of 6 |
| Prog drums, 120 BPM | 1 of 6. 3 were steady at another tempo |

## Decisions

1. **One engine for all four instruments.** Other instruments, and notes outside the key, are blocked while the model writes.
   An earlier plan had a separate chord engine for piano and pad. In these styles the model does well enough without it.
2. **Timing:** allow only on-beat starts, then find the take's real tempo, convert to beats with that, then snap. Keep its swing. Skip loose takes.
3. **Odd meters** are cut from 4/4, because the model ignores them.
4. **Velocity** follows the beat, with small seeded variation.
5. **Preview** uses the General MIDI sounds in macOS, so listening needs no setup in Live.
6. **Native Swift and AppKit, no Python in the app.** Signed for this Mac only, no App Sandbox.

## Steps

1. **Engine and command line.** Done.
2. **The app**, all four instruments. Built. Dragging into Live still needs a test in Live.
3. **Rate by ear.** At least 4 keepers in 12 clips, or change the engine: patterns for swung drums, chords for piano and pad.
4. **Send to Live.** Built with our own helper instead of AbletonOSC, over a socket file instead of a network port. Tested against
   a stand-in. It still needs a test in Live 11.3.43.
5. **Tune the model.** Not yet. See below.

## Timing and tuning, 2026-12-28

Allowing note starts only on sixteenths at the asked tempo raised steady takes from 10 of 27 to 23 of 27 (dream pop drums 4 to 8,
prog drums 2 to 7, prog synth 4 to 8, of 9 each). Backbeat and bar-to-bar repetition stayed in the same range. It costs swing.

Fine-tuning is possible, but it can wait until clips have been rated by ear. What was checked at the source:

- MIDI-LLM's training code isn't public, only guidelines. Its authors did fine-tune it on lead sheets.
- MidiCaps (168k captioned files, CC BY-SA 4.0) has genre, tempo and meter fields. Groove MIDI (1,150 drum performances, 13.6 hours,
  CC BY 4.0) was played to a metronome and includes rock, but few odd meters.
- mlx-lm can train a LoRA for Llama models on a Mac. Whether it accepts this model's token IDs directly is unproven.
- A shared model must have a name that starts with "Llama" and say "Built with Llama".

## Still unknown

- Whether Live accepts a drag straight from the app, and what loop length it gives an imported clip.
- How it sounds. No clip has been rated yet.
- Whether swing is missed.
