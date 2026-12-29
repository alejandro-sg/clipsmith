# clipsmith

Mac app that turns a description into MIDI clips for Ableton Live, with a local model. Usage is in README.md, and the plan and
measurements are in `docs/mac-app-plan.md`.

## Layout

- `Sources/ClipsmithCore`: no UI. `Server` runs llama-server, `Tokens` decodes, `Groove` finds the beat, `Clip` fits bars and
  velocity, `MidiFile` writes, `Library` names and files clips, `Studio` makes takes until enough are steady.
  `Sounds` builds the preview's sampler presets.
- `Sources/Clipsmith`: the app. `Record` draws a take and handles play, mute, turn and drag. `Thinking` draws one being written. `Word` is a changeable word in the
  sentence. `Clipsmith make` is the same engine on the command line.
- `live/Clipsmith`: the helper that runs inside Live, on Python 3.7. `Live.swift` talks to it and installs it. `tests/fake_live.py`
  stands in for Live.
- `clipsmith/`: the first Python version. The app needs it only for `fetch`. `tests/fake_server.py` is used by both test suites.

- `docs/index.html`: the website, https://alejandrosierra.com/clipsmith. GitHub Pages serves it from `main`, and the portfolio
  repo shows it under that address, so its file paths start with `/clipsmith/`. One file, no build step or trackers. Its takes
  are real and unedited. Keep its claims in line with README.md.
- `Resources/logo.svg`: the logo. `docs/icon.svg` is a copy, and `swift scripts/icon.swift` makes the app icon.

## Rules

1. Keep the system prompt, its trailing space and the sampling values the same as upstream's `generate_transformers.py`.
   The model was trained on that format.
2. `llama-server` listens on 127.0.0.1 only, and must stop however the app ends, even after a crash.
   It needs a new random key on each launch, passed in the environment. Without one, any web page could use it.
3. Never commit weights or generated clips, and never overwrite a `ratings.tsv`, a saved clip, or a clip in Live.
   Never copy Live's samples into this repo, the app or the website. `Sounds` reads them from the user's own Live.
   Clips are filed as instrument, style, then a name with tempo, key, length and the user's words. Unused takes leave no file.
4. The music is indie and alt rock, prog rock and dream pop. Judge prompts, defaults and tests against those styles.
5. The window is a record sleeve: one flat color per instrument, dark ink, condensed type. No panels, gradients or glows.
   Everything done with the mouse also needs a key or a menu item.
6. AppKit only, no dependencies. It must build with the Command Line Tools.
7. The Mac app follows `docs/mac-app-plan.md`, one step at a time.

## Verify

- `scripts/test.sh` (Swift) and `uv run python -m unittest discover -s tests -t .` (Python). Seconds, no network or weights.
- `scripts/shots.sh FOLDER drums,pad` makes real takes, clicks the real controls, prints `ok` or `FAILED`, and saves pictures.
  It opens a window and plays sound. Don't click it while it runs.
