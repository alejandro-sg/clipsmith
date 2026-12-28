"""Run MIDI-LLM through a short-lived llama-server on this machine."""

import json
import os
import secrets
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

from clipsmith.amt import MIDI_START

# The wording, the trailing space and the sampling values match upstream's generate_transformers.py.
SYSTEM_PROMPT = (
    "You are a world-class composer. Please compose some music according to the following description: "
)
MAX_TOKENS = 2046
START_TIMEOUT = 120
REQUEST_TIMEOUT = 300


class EngineError(Exception):
    pass


class Engine:
    def __init__(self, model: Path):
        self.model = Path(model)
        self.process = None
        self.key = secrets.token_hex(32)  # so web pages and other programs can't use the server

    def __enter__(self):
        if not self.model.is_file():
            raise EngineError(f"no model at {self.model}. Run: python -m clipsmith fetch")
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        self.url = f"http://127.0.0.1:{port}"
        self.log = tempfile.TemporaryFile("w+", errors="replace")
        command = ["llama-server", "-m", str(self.model), "--host", "127.0.0.1", "--port", str(port),
                   "-c", "4096", "-np", "1", "--offline", "--alias", "clipsmith"]
        env = os.environ | {"LLAMA_API_KEY": self.key, "LLAMA_ARG_CORS_ORIGINS": "localhost", "LLAMA_ARG_UI": "0"}
        try:
            self.process = subprocess.Popen(command, stdout=self.log, stderr=self.log, env=env)
            self._wait_until_ready()
        except FileNotFoundError:
            self._stop()
            raise EngineError("llama-server not found. Run: brew install llama.cpp") from None
        except BaseException:
            self._stop()
            raise
        return self

    def __exit__(self, *exc):
        self._stop()

    def _stop(self):
        if self.process:
            self.process.terminate()
            try:
                self.process.wait(10)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.log.close()

    def _wait_until_ready(self):
        deadline = time.monotonic() + START_TIMEOUT
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                self.log.seek(0)
                raise EngineError("llama-server stopped while starting:\n" + self.log.read()[-1500:])
            try:
                urllib.request.urlopen(self.url + "/health", timeout=2).close()
                return
            except OSError:  # not listening yet, or still loading the model
                time.sleep(0.1)
        raise EngineError(f"llama-server wasn't ready after {START_TIMEOUT} s")

    def _post(self, path: str, body: dict) -> dict:
        request = urllib.request.Request(
            self.url + path,
            json.dumps(body).encode(),
            {"Content-Type": "application/json", "Authorization": f"Bearer {self.key}"},
        )
        try:
            with urllib.request.urlopen(request, timeout=REQUEST_TIMEOUT) as response:
                return json.load(response)
        except urllib.error.HTTPError as e:
            detail = e.read(500).decode(errors="replace")
            raise EngineError(f"llama-server answered {e.code} on {path}: {detail}") from None
        except (OSError, ValueError) as e:
            raise EngineError(f"llama-server failed on {path}: {e}") from None

    def generate(self, prompt: str, seed: int, max_tokens: int = MAX_TOKENS) -> tuple[list[int], float]:
        """Return the raw token IDs and the speed in tokens per second."""
        text = self._post("/tokenize", {
            "content": f"{SYSTEM_PROMPT}{prompt} ", "add_special": True, "parse_special": False,
        })["tokens"]
        answer = self._post("/completion", {
            "prompt": text + [MIDI_START],
            "n_predict": max_tokens,
            "seed": seed,
            "temperature": 1.0,
            "top_p": 0.98,
            "top_k": 0,
            "min_p": 0.0,
            "cache_prompt": False,
            "return_tokens": True,
        })
        return answer["tokens"], answer.get("timings", {}).get("predicted_per_second", 0.0)
