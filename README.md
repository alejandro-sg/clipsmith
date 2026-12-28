# Clipsmith

[Try it in the browser](https://alejandro-sg.github.io/clipsmith/): play along with takes the app made.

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
| Use a take | Drag it into Live | ⌘R shows the file in Finder |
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

## What to know

- The model writes freely, with no bars or beat. Clipsmith finds each take's own tempo, fits it to your bars, and skips takes
  that don't hold a steady beat. Often half are skipped, and more in prog.
- It ignores odd meters. For 3/4, 5/4 and 7/8 the app cuts or extends 4/4 bars.
- It has no velocity. The app accents the beat instead.
- The model server only accepts calls from the app, stops with it, and frees most of its memory after 5 minutes unused.
- The preview uses the plain General MIDI sounds in macOS. Your sounds in Live will be better.

## Licences

The code is under the MIT licence. The website font, Instrument Sans, is under the SIL Open Font License.

The model is under the [Llama 3.2 Community License](https://github.com/slSeanWU/MIDI-LLM/blob/main/LICENSE.md). Built with
Llama. The weights aren't in this repo: `fetch` gets a
[third-party GGUF conversion](https://huggingface.co/mradermacher/MIDI-LLM_Llama-3.2-1B-GGUF), pinned by checksum. The token
layout comes from [anticipation](https://github.com/jthickstun/anticipation) (Apache-2.0).
