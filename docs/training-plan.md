# Plan: a better music model

Saved for later. Nothing here is built, and no step downloads or trains anything until the owner says so.

Written 2026-12-28 from a researched draft, then checked against this repo, the `mlx-lm` and `llama.cpp` source and the Groove MIDI
index. Numbers marked † are starting guesses, not measured or sourced.

## Order

Each stage can end the work. Don't start one before the stage above it passes.

1. **Rate the current model.** 12 takes per instrument, keep or drop. If at least 4 of 12 drum takes are keepers and nothing
   specific bothers you, stop: tuning isn't needed yet.
2. **Try Fermata.** It could fix odd meters and loudness, which tuning can't.
3. **Tune MIDI-LLM on drums**, only if the complaint is dull or unconvincing grooves.
4. **Tune the keys**, only if the drum version wins its listening test.

## What tuning can and can't do

- **Can:** more convincing grooves, fills and repetition.
- **Can't:** loudness (the token format has none) or swing (Clipsmith allows only straight sixteenths).
- **Unlikely:** 5/4 and 7/8. Groove MIDI has one 5/4 file and no 7/8.

## Other models

Read from their own pages on 2026-12-28. None has been run or heard.

| Model | Size and licence | Drums | Text prompt | Bars and tempo | Loudness | Runs in |
|---|---|---|---|---|---|---|
| MIDI-LLM (now) | 1.84 GB Q8, Llama 3.2 | Yes | Yes | Tempo in words, no bars | No | llama.cpp |
| [Fermata 0.2B](https://huggingface.co/haster/Fermata-0.2B-v1) | 0.4 GB, Apache 2.0 | Yes, one key too high | No, 9 broad genres | Both, any meter | Yes | transformers, vLLM. Llama layout, so llama.cpp is likely but unproven |
| [BPE-on-AMT](https://huggingface.co/Junnuo/BPE-on-AMT-MIDI) | 135M, MIT code, weights under the data's terms | Yes | Yes | No bars | Yes | transformers |
| [musicar-S-caption](https://huggingface.co/Dimitri-206265/musicar-S-caption) | 119M, CC BY-NC-SA 4.0 | Multi-instrument, drums unchecked | Yes | Follows tempo better than MIDI-LLM in its author's test | Unchecked | its own PyTorch package |
| [Text2midi](https://huggingface.co/amaai-lab/text2midi) | about 250M, Apache 2.0 | Unchecked | Yes | Tempo in words | Unchecked | PyTorch |

Ollama's own library has no music model. Its community uploads include ChatMusician (7.2 GB, writes ABC notation) and an undocumented
"midi-composer". Neither looks better for drums. Search again before starting, because this changes monthly.

## Stage 2: try Fermata

Needs approval: 0.4 GB of weights, pinned to revision `18b647098f579ee41db67c0ad4c7f7f39ce0eac1`.

1. In a scratch folder, run it with `transformers` from the header format on its page:
   `<BOS> <GENRE_popular> <ENSEMBLE_band> <TEMPO_120> <KEY_0:minor> <METER_7/8> <PLAN> <DRUM_TRACK> <PLAN_END>`.
2. Write a small decoder for its bar tokens. Subtract 1 from drum pitches, as its page advises.
3. Make 12 drum takes in 4/4 and 12 in 7/8, plus 12 piano and 12 pad takes.
4. Compare them blind with MIDI-LLM, using the listening test below.

**Stop if** fewer than 4 of 12 are keepers in both 4/4 and 7/8. It was trained on sheet music and may sound stiff. It also can't
follow a description, so a win probably means offering it for odd meters only.

## Stage 3: tune MIDI-LLM on drums

Needs approval: the original weights (3.45 GB, `slseanwu/MIDI-LLM_Llama-3.2-1B`), Groove MIDI without audio (3.3 MB), `mlx-lm`, and
llama.cpp's conversion scripts.

Code goes in a top-level `train/` folder with its own `pyproject.toml`, so the app keeps no dependencies. Ignore `train/data/`,
`train/runs/` and `*.safetensors` in git. Pin every download by revision and SHA-256.

### What the data holds

Counted from Groove MIDI's `info.csv`:

- 1,150 files, 13.6 hours. 1,138 are in 4/4. 647 are short fills and 503 are beats.
- Rock is the largest group: 341 files, 4.3 hours. 204 are 4/4 beats, enough for about 564 ten-bar windows that don't overlap.
- **Only 10 files are labelled indie, 3 prog, and none dream pop.** Alone, this set teaches better rock drumming, not our three
  genres.

So the pilot asks one question: does real drumming make takes better? For genre, add drum tracks from MidiCaps files whose genre and
tempo match, and check a sample by ear first. That needs its own approval (1.6 GB of MIDI and 0.4 GB of captions).

### Examples

| Part | Tokens |
|---|---|
| Prompt | `Server.systemPrompt` + `Request.prompt` + a space, through the Llama 3.2 tokenizer with special tokens on |
| Start | 183282 |
| Each note | onset 128256 + t, duration 138256 + d, note 139256 + 128 × 128 + pitch |
| End | 128001, only where the performance really ends |

`t` counts 10 ms steps from the window's start, 0 to 9999. `d` is 1 to 999. Notes are sorted by onset, then pitch.

1. **Use ten-bar windows, not 1 to 8 bar loops.** The app asks for two more bars than the user wants, up to ten, then finds the bar
   line and stops the model itself. Short examples with an end token would teach it to stop early. Cut on a bar line. Keep
   performances of at least four bars, uncut and with the end token.
2. **Stay within 1,200 music tokens** (400 notes), the app's own limit. Cut longer windows at a note, with no end token.
3. **Put onsets exactly where the app allows them:** `round(step × 1500 / bpm)`, with the whole-number tempo in the caption. Work out
   the step from the performance's true tempo first. Any other rounding teaches tokens the app then blocks.
4. **Leave out** swung and shuffle performances, because snapping ruins them. Drop windows where notes sit far from the grid before
   snapping (`Groove.find` decides), and windows with fewer than 8 different onsets.
5. **Map pitches** to the kit the app uses (`Clip.kitPitch`), within 35 to 59.
6. **Captions:** build them with the app's own `Request.prompt`, through a small command that prints it, so the wording can't drift.
   - Indie and prog labels get their style. Plain rock gets "Indie alternative rock", which is a guess. Don't label anything dream pop.
   - Fill the description from facts measured in the window, such as "busy hi-hats", "half-time" or "sparse". Leave it empty in
     about half of them, so the model learns both.
7. **Tempo changes:** up to 5% either way, as MIDI-LLM's authors did, then redo step 3. No other changes to the notes.
8. **Hold out whole drummers**, not files, for testing: about 10% of windows. Windows from one session must never be on both sides.

### Training

- LoRA through `mlx-lm`'s Python trainer. Its command line takes only text, but `iterate_batches` accepts `(tokens, prompt length)`.
- Write our own batch function. As read, the stock loss also scores one padding token after each example, which would teach token 0.
  Count the prompt as everything up to and including 183282, so only music is scored.
- Start with rank 16†, scale 2†, dropout 0.05†, learning rate 5e-5†, batch 4†, all 16 layers, for 3 passes† over the data.
- Change one thing at a time: learning rate first, then rank (8 or 32), then passes. At most four runs.
- Save about 8 checkpoints a run.

### Checks before a full run

1. **Tokens:** encode a known MIDI file, decode it with `Tokens.decode` and `clipsmith/amt.py`, and get the same notes. Prompt IDs must
   equal the server's `/tokenize` answer.
2. **Allowed tokens:** no example may contain a token in `Request.bannedTokens` for its own caption.
3. **Speed and memory:** 50 steps at full length. Work out the full run from that and tell the owner before going on.
4. **Memorising:** train on 8 windows until the loss is near zero, then sample through the app with its limits on. They must come back
   nearly note for note.
5. **Conversion:** merge at bf16, then `convert_hf_to_gguf.py`, then `llama-quantize` to Q8_0. Don't use `mlx-lm`'s own GGUF export: it
   writes the wrong tokenizer type for Llama 3. Compare the top 10 next-token choices between MLX and llama-server at 20 positions, at
   bf16 and at Q8. Random takes can't be compared.

**Stop if** any check fails and the cause isn't found, or if the full run would take longer than one night†.

### Judging it

Timing, key and instrument don't count. The app forces all three, so they look perfect whatever the model does.

**By numbers, to pick a checkpoint.** Compare against the current model and the held-out drummers:

- loss on the held-out drummers
- backbeat, bar-to-bar repetition, kit pieces used, notes per bar, and fills in the last bar
- variety: 20 seeds of one prompt, and how different they are. Also the share of windows copied from the training data
- usable takes out of 20, and how many are malformed

Drop a checkpoint if variety falls more than 20%† below the current model, or if it copies training windows.

**By ear, to decide.** One checkpoint, 20 pairs of drum takes: current and tuned, same prompt and seed, random order, names hidden.
Cover all three styles and tempos from 80 to 160 BPM.

- **Keep** if the tuned take wins at least 15 of 20. Luck alone gives that about 2% of the time.
- **Drop** at 12 or fewer. Between them, run 20 new pairs once, and keep only with 27 of 40.
- Report dream pop separately. It has no training examples and may get worse.

### Using it in the app

Try shipping only the LoRA, not a second model. llama-server can load an adapter with `--lora` and set its strength per request, so
drums would use it and the other instruments would stay exactly as they are. Rolling back means removing one small file.
Unproven: `convert_lora_to_gguf.py` expects PEFT's file format, so `mlx-lm`'s adapter needs its weights renamed and transposed.

If that fails, use a merged model for drums only. That costs another 1.84 GB on disk, and memory while both are loaded.

Either way, keep the current model file untouched, and don't edit `Server.modelURL` or `modelSize` in place. A local file has no
download address, so `fetch` needs a way to install one before anybody else can use it.

## Stage 4: keys

Repeat stage 3 with piano, pad and synth parts from MidiCaps, one adapter per instrument. Before training, listen to 30 parts: many
files are transcriptions of whole songs, and one part alone may not make sense. Keep the key in the caption right after any change
of pitch.

## If the tuned model is shared

- **Llama 3.2 licence:** the name must start with "Llama", with "Built with Llama" shown and the licence and notice included.
- **Groove MIDI, CC BY 4.0:** credit it.
- **MidiCaps, CC BY-SA 4.0:** whether share-alike reaches a model trained on it is a legal question. Settle it before publishing. The
  songs behind the MIDI files may have their own rights too.

Keeping it on one Mac avoids most of this.
