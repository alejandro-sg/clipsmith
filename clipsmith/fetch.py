"""Download the model weights and check them."""

import hashlib
import urllib.request
from pathlib import Path

NAME = "MIDI-LLM_Llama-3.2-1B.Q8_0.gguf"
MODEL_PATH = Path.home() / ".cache" / "clipsmith" / NAME
URL = (
    "https://huggingface.co/mradermacher/MIDI-LLM_Llama-3.2-1B-GGUF/resolve/"
    f"580dddd21de636fd527d2a2febd78cd56af04e20/{NAME}"
)
SIZE = 1841405120
SHA256 = "7341ebe0fe1e78f7766b247762e2830b28fdd5b03c6e2c765ba97391405dda5b"


class FetchError(Exception):
    pass


def fetch(url: str = URL, size: int = SIZE, sha256: str = SHA256, dest: Path = MODEL_PATH) -> None:
    if dest.exists():
        print("Checking the model already here")
        with dest.open("rb") as f:
            if (dest.stat().st_size, hashlib.file_digest(f, "sha256").hexdigest()) == (size, sha256):
                return
        print("It's damaged, so it will be replaced")
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_suffix(".part")
    digest, received = hashlib.sha256(), 0
    try:
        with urllib.request.urlopen(url, timeout=60) as response, part.open("wb") as f:
            while chunk := response.read(1 << 20):
                f.write(chunk)
                digest.update(chunk)
                received += len(chunk)
                print(f"\rDownloading: {received / size:.0%} of {size / 1e9:.2f} GB", end="", flush=True)
        print()
        _check(received, digest.hexdigest(), size, sha256)
        part.replace(dest)
    except OSError as e:
        raise FetchError(f"download failed: {e}") from None
    finally:
        part.unlink(missing_ok=True)


def _check(size: int, digest: str, want_size: int, want_digest: str) -> None:
    if (size, digest) != (want_size, want_digest):
        raise FetchError(f"wrong file: {size} bytes, SHA-256 {digest}")
