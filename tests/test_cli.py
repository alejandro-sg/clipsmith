import contextlib
import hashlib
import io

import mido

from clipsmith.__main__ import main
from clipsmith.fetch import FetchError, fetch
from tests.support import FakeServerCase


class CliTest(FakeServerCase):
    def run_cli(self, *args):
        self.err = io.StringIO()
        with contextlib.redirect_stderr(self.err), contextlib.redirect_stdout(io.StringIO()):
            try:
                return main([str(a) for a in args])
            except SystemExit as e:
                return e.code

    def generate(self, prompt="synth pad", **extra):
        self.out = self.tmp / "clips" / "a.mid"
        args = {"model": self.model, "seed": 1, **extra}
        flags = [x for k, v in args.items() for x in (f"--{k}", v)]
        return self.run_cli("generate", "--prompt", prompt, "--out", self.out, *flags)

    def assert_nothing_written(self):
        self.assertEqual(list(self.tmp.glob("clips/*")), [])

    def test_generate(self):
        self.assertEqual(self.generate(), 0, self.err.getvalue())
        self.assertAlmostEqual(mido.MidiFile(self.out).length, 1.0)
        self.assertEqual([p.name for p in self.out.parent.iterdir()], ["a.mid"])
        self.assert_server_stopped()

    def test_bad_arguments(self):
        for args in ({"prompt": ""}, {"prompt": "  "}, {"seed": -1}, {"max-tokens": 2}, {"max-tokens": 5000}):
            with self.subTest(args):
                self.assertEqual(self.generate(**args), 2)
                self.assert_nothing_written()
        self.assertEqual(self.records(), [])

    def test_failures_write_nothing(self):
        self.assertEqual(self.generate(model=self.tmp / "none.gguf"), 1)
        self.assert_nothing_written()
        for mode in ("die", "error", "text"):
            with self.subTest(mode):
                self.set_env(FAKE_MODE=mode)
                self.assertEqual(self.generate(), 1)
                self.assert_nothing_written()

    def test_failure_keeps_existing_file(self):
        self.generate()
        before = self.out.read_bytes()
        self.set_env(FAKE_MODE="text")
        self.assertEqual(self.generate(), 1)
        self.assertEqual(self.out.read_bytes(), before)

    def audition(self):
        prompts = self.tmp / "prompts.txt"
        prompts.write_text("# comment\nboom bap drums\n\nsynth pad\n")
        self.dir = self.tmp / "set"
        return self.run_cli("audition", "--prompts", prompts, "--seeds", "1,2", "--out", self.dir, "--model", self.model)

    def test_audition(self):
        self.assertEqual(self.audition(), 0, self.err.getvalue())
        self.assertEqual(len(list(self.dir.glob("*.mid"))), 4)
        rows = (self.dir / "ratings.tsv").read_text().splitlines()
        self.assertEqual(len(rows), 5)
        self.assertTrue(rows[1].startswith("01-boom-bap-drums-s1.mid\t"))
        self.assertEqual(sum("pid" in r for r in self.records()), 1)

    def test_audition_never_overwrites_ratings(self):
        self.audition()
        (self.dir / "ratings.tsv").write_text("mine")
        self.assertEqual(self.audition(), 1)
        self.assertEqual((self.dir / "ratings.tsv").read_text(), "mine")

    def test_audition_reports_failed_clips(self):
        self.set_env(FAKE_MODE="text")
        self.assertEqual(self.audition(), 1)
        self.assertEqual((self.dir / "ratings.tsv").read_text().count("failed"), 4)


class FetchTest(FakeServerCase):
    def test_fetch(self):
        source, dest = self.tmp / "src", self.tmp / "models" / "m.gguf"
        source.write_bytes(b"weights")
        sha = hashlib.sha256(b"weights").hexdigest()
        for size, digest in ((7, "0" * 64), (8, sha)):
            with self.subTest(size=size), self.assertRaises(FetchError):
                fetch(source.as_uri(), size, digest, dest)
            self.assertEqual(list(self.tmp.glob("models/*")), [])
        fetch(source.as_uri(), 7, sha, dest)
        self.assertEqual(dest.read_bytes(), b"weights")
        dest.write_bytes(b"damaged")
        fetch(source.as_uri(), 7, sha, dest)
        self.assertEqual(dest.read_bytes(), b"weights")
        source.unlink()
        fetch(source.as_uri(), 7, sha, dest)  # already there, so no download
