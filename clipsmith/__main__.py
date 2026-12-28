import argparse
import os
import re
import signal
import sys
import tempfile
from pathlib import Path

from clipsmith.amt import DecodeError, decode
from clipsmith.engine import MAX_TOKENS, Engine, EngineError
from clipsmith.fetch import MODEL_PATH, FetchError, fetch
from clipsmith.midi import MidiError, to_midi


class AuditionError(Exception):
    pass


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    # Turn a plain kill into a normal exit, so the server is stopped too.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        return args.run(args)
    except (AuditionError, DecodeError, EngineError, FetchError, MidiError, OSError) as e:
        print(f"clipsmith: {e}", file=sys.stderr)
        return 1


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="clipsmith", description="Text prompt to MIDI clip, on this Mac.")
    commands = parser.add_subparsers(required=True)

    command = commands.add_parser("fetch", help="download the model (1.84 GB)")
    command.set_defaults(run=run_fetch)

    command = commands.add_parser("generate", help="write one clip")
    command.add_argument("--prompt", type=prompt_text, required=True)
    command.add_argument("--out", type=Path, required=True)
    command.add_argument("--seed", type=seed, required=True)
    command.set_defaults(run=run_generate)
    add_model_options(command)

    command = commands.add_parser("audition", help="write a set of clips to rate by ear")
    command.add_argument("--prompts", type=Path, required=True, help="one prompt per line, # for comments")
    command.add_argument("--seeds", type=lambda s: [seed(x) for x in s.split(",")], default=[1, 2])
    command.add_argument("--out", type=Path, required=True, help="folder for the clips and ratings.tsv")
    command.set_defaults(run=run_audition)
    add_model_options(command)
    return parser.parse_args(argv)


def add_model_options(command):
    command.add_argument("--model", type=Path, default=MODEL_PATH)
    command.add_argument("--max-tokens", type=token_count, default=MAX_TOKENS, help="three per note")


def prompt_text(value: str) -> str:
    if not value.strip():
        raise argparse.ArgumentTypeError("the prompt is empty")
    return value.strip()


def seed(value: str) -> int:
    if not value.strip().isdecimal() or int(value) >= 2**32 - 1:
        raise argparse.ArgumentTypeError("a seed is a whole number from 0 to 4294967294")
    return int(value)


def token_count(value: str) -> int:
    if not value.isdecimal() or not 3 <= int(value) <= MAX_TOKENS:
        raise argparse.ArgumentTypeError(f"use 3 to {MAX_TOKENS}")
    return int(value)


def run_fetch(args) -> int:
    fetch()
    print(MODEL_PATH)
    return 0


def run_generate(args) -> int:
    with Engine(args.model) as engine:
        print(make_clip(engine, args.prompt, args.seed, args.max_tokens, args.out))
    return 0


def run_audition(args) -> int:
    prompts = [line.strip() for line in args.prompts.read_text().splitlines()]
    prompts = [p for p in prompts if p and not p.startswith("#")]
    if not prompts:
        raise AuditionError(f"no prompts in {args.prompts}")
    ratings = args.out / "ratings.tsv"
    if ratings.exists():
        raise AuditionError(f"{ratings} exists. Use a new folder, so your ratings are kept")

    rows, failed = ["clip\tkeep or drop\tnotes\tprompt"], 0
    with Engine(args.model) as engine:
        for number, prompt in enumerate(prompts, 1):
            slug = re.sub(r"[^a-z0-9]+", "-", prompt.lower())[:40].strip("-")
            for s in args.seeds:
                name, note = f"{number:02}-{slug}-s{s}.mid", ""
                try:
                    print(make_clip(engine, prompt, s, args.max_tokens, args.out / name), flush=True)
                except (DecodeError, MidiError) as e:
                    failed += 1
                    note = f"failed: {e}"
                    print(f"{name}: {note}", file=sys.stderr)
                rows.append(f"{name}\t\t{note}\t{prompt}")
    write_file(ratings, ("\n".join(rows) + "\n").encode())
    return 1 if failed else 0


def make_clip(engine: Engine, prompt: str, seed: int, max_tokens: int, out: Path) -> str:
    tokens, speed = engine.generate(prompt, seed, max_tokens)
    notes, malformed = decode(tokens)
    write_file(out, to_midi(notes))
    seconds = max(n.onset + n.duration for n in notes) / 100
    instruments = len({n.instrument for n in notes})
    return (f"{out}: {len(notes)} notes, {instruments} instruments, {seconds:.1f} s of music, "
            f"{malformed} malformed, {speed:.0f} tokens/s")


def write_file(path: Path, data: bytes) -> None:
    """Write through a temporary file, so a failure never leaves half a file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temp = tempfile.mkstemp(dir=path.parent, prefix=".clipsmith-")
    try:
        with os.fdopen(handle, "wb") as f:
            f.write(data)
        os.chmod(temp, 0o644)
        os.replace(temp, path)
    except BaseException:
        os.unlink(temp)
        raise


if __name__ == "__main__":
    sys.exit(main())
