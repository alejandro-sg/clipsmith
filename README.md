# clipsmith

Turns a text prompt into a MIDI file, on your Mac, with no cloud service. It runs
[MIDI-LLM](https://github.com/slSeanWU/MIDI-LLM) (Llama 3.2 1B plus MIDI tokens) through llama.cpp.

This version exists to answer one question by ear: is the output worth using in Ableton Live?

## Set up

Needs an Apple Silicon Mac, [uv](https://docs.astral.sh/uv/) and llama.cpp (`brew install llama.cpp`).

```sh
uv sync
uv run python -m clipsmith fetch    # 1.84 GB, to ~/.cache/clipsmith
```

## Use

```sh
uv run python -m clipsmith generate --prompt "Funky bass line in E minor" --seed 1 --out out/bass.mid
uv run python -m clipsmith audition --prompts prompts/audition.txt --seeds 1,2 --out out/audition-1
```

The same prompt, seed and llama.cpp version give the same file. A shorter clip needs fewer tokens: `--max-tokens 600` is
200 notes.

To rate a set, set Live to **120 BPM**, drag the clips in, and write `keep` or `drop` in `ratings.tsv`. At any other tempo
the clips play at the wrong speed.

## Limits of the model

- No bars or tempo. Notes fall on 10 ms steps, so clips don't line up with Live's grid. A BPM in the prompt is only a hint.
- No velocity. Every note is written at 90.
- It was trained on whole songs, so a prompt for one instrument can still return several.

## Licences

The model is under the [Llama 3.2 Community License](https://github.com/slSeanWU/MIDI-LLM/blob/main/LICENSE.md). Built with
Llama. The weights aren't in this repo: `fetch` gets a
[third-party GGUF conversion](https://huggingface.co/mradermacher/MIDI-LLM_Llama-3.2-1B-GGUF), pinned by checksum. The token
layout comes from [anticipation](https://github.com/jthickstun/anticipation) (Apache-2.0).
