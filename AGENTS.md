# clipsmith

Text prompt to MIDI file, locally. Usage and model limits are in README.md.

## Layout

- `clipsmith/engine.py`: starts and stops `llama-server`, builds the prompt, returns raw token IDs.
- `clipsmith/amt.py`: token IDs to notes. `clipsmith/midi.py`: notes to a MIDI file.
- `clipsmith/fetch.py`: downloads and checks the weights. `clipsmith/__main__.py`: the commands.
- `tests/`: offline. `fake_server.py` stands in for `llama-server`.

## Rules

1. Keep the prompt wording, its trailing space and the sampling values the same as upstream's `generate_transformers.py`.
   The model was trained on that format.
2. `llama-server` listens on 127.0.0.1 only, and must be stopped however a command ends.
3. A failed command writes no clip, and `audition` never overwrites a `ratings.tsv`: it holds ratings made by hand.
4. Never commit weights or generated clips.
5. No daemon, plugin, Live bridge, grid fitting or humanizer until the listening test says the output is worth it.

## Verify

`uv run python -m unittest discover -s tests -t .` (about 3 seconds, no network or weights). After changing `engine.py` or
`amt.py`, also generate one real clip twice with the same seed and compare the files.
