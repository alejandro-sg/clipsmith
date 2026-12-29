# Clipsmith

[Try it in the browser](https://alejandrosierra.com/clipsmith): play along with takes the app made, or download one
as MIDI.

A Mac companion for Ableton Live. Pick drums, synth, pad or piano, describe a part, and drag the take you like into Live as an
editable MIDI clip. It runs on your Mac, with no cloud service.

The takes are a base to play over, not final parts. Get a beat or a pad down fast, work on your own instrument, and record the
real drums and keys later.

It's made for indie and alt rock, prog rock and dream pop. The music comes from
[MIDI-LLM](https://github.com/slSeanWU/MIDI-LLM) (Llama 3.2 1B plus MIDI tokens), run through llama.cpp.

## Set up

Needs an Apple Silicon Mac on macOS 15 or later, the Command Line Tools, [uv](https://docs.astral.sh/uv/) and llama.cpp
(`brew install llama.cpp`).

```sh
uv run python -m clipsmith fetch    # the model: 1.84 GB, to ~/.cache/clipsmith
scripts/build.sh                    # makes build/Clipsmith.app
open build/Clipsmith.app
```

## Use

Each take is a record: one turn is the whole loop, starting at the top, with low notes near the middle.

| To | Do this | Or press |
|---|---|---|
| Choose the instrument | Click its name | ⌘1 to ⌘4 |
| Change style, key, length or meter | Click the word | Tab, then Space |
| Change the tempo | Drag the number, type it, or click it in time | Up and Down |
| Make three takes, or stop | Make Takes | Return |
| Play or stop | Click the middle | ⌘P, or Space |
| Mute one drum or one note | Click its ring | Take menu |
| Move where the loop starts | Turn the rim | ⌘[ and ⌘] |
| Go through the takes | Click a small record | ⌘← and ⌘→ |
| Use a take | Click Send, or drag it into Live | ⌘L sends, ⌘R shows the file in Finder |
| See every clip you've used | | ⌘O |

Takes you use are kept in `~/Music/Clipsmith`, by instrument and then style:

```
Drums/Prog rock/Prog rock drums, 120 BPM, 7-8, 4 bars, tom fills.mid
Pad/Dream pop/Dream pop pad, 95 BPM, D major, 4 bars, slow and lush.mid
```

Search by tempo, key, style or your own words, in Finder or in Live's browser once you add the folder there under Places. A
changed version of a take gets a number, and nothing is overwritten. Takes you don't use leave no file. Live copies the notes
into your Set, so you can move or delete the files later. The window stays above Live. Turn that off with ⌘T.

The same takes from the command line:

```sh
.build/release/Clipsmith make --focus pad --style dreamPop --text "slow, lush" --bpm 95 --key "D major" --out out/pads
```

## Connect to Live

Dragging works without any setup. For the Send button, Clipsmith adds a small helper to your Ableton User Library the first time
you click it (or choose Take > Set Up Live). Then, once:

1. Quit Live and open it again.
2. In Live's Preferences, open Link Tempo MIDI.
3. Under Control Surface, pick Clipsmith in an empty row. Leave Input and Output on None.

Send puts the take on the selected MIDI track: at the next bar from the playhead in the Arrangement, or in the next empty slot in
the Session. It moves past clips in the way and never replaces one. If the selected track can't take MIDI, it adds a new track.
Undo in Live takes it back. Clipsmith also follows the Set's tempo and meter. The two talk through a file only you can open, not
the network.

## What to know

- The model has no sense of bars or beats, so Clipsmith only lets notes start on a sixteenth at your tempo. That means straight
  time: no swing or triplets. The few takes that still don't work are skipped.
- It ignores odd meters. For 3/4, 5/4 and 7/8 the app cuts or extends 4/4 bars.
- It has no velocity. The app accents the beat instead.
- The model server only accepts calls from the app, stops with it, and frees most of its memory after 5 minutes unused.
- The preview plays drums and piano with the Dry Session Kit and Grand Piano that come with Live, read from your copy of Live. The pad
  is made by Clipsmith. The synth, and drums and piano on a Mac without those Live sounds, use the plain General MIDI sounds in macOS.
- While a take is written, the record tips back. White towers are the notes the model considered, taller where they were likelier.
  The colored notes are the ones it wrote, and the wall around the edge shows how unsure it was. With Reduce Motion on, only the notes show.

## Licences

The code is under the MIT licence. The website font, Hedvig Letters Sans, is under the SIL Open Font License.

The model is under the [Llama 3.2 Community License](https://github.com/slSeanWU/MIDI-LLM/blob/main/LICENSE.md). Built with
Llama. The weights aren't in this repo: `fetch` gets a
[third-party GGUF conversion](https://huggingface.co/mradermacher/MIDI-LLM_Llama-3.2-1B-GGUF), pinned by checksum. The token
layout comes from [anticipation](https://github.com/jthickstun/anticipation) (Apache-2.0).
