"""DiveSpeak's persistent CPU synthesizer. Only protocol messages go to stdout."""

import base64
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sys


REPO = "hexgrad/Kokoro-82M"
REVISION = "f3ff3571791e39611d31c381e3a41a3af07b4987"
# The GUI launched by Finder may have different shell settings than Terminal.
CACHE = Path.home() / ".cache" / "huggingface" / "hub"
FILES = {
    "config.json": "5abb01e2403b072bf03d04fde160443e209d7a0dad49a423be15196b9b43c17f",
    "kokoro-v1_0.pth": "496dba118d1a58f5f3db2efc88dbdc216e0483fc89fe6e47ee1f2c53f18ad1e4",
    "voices/af_heart.pt": "0ab5709b8ffab19bfd849cd11d98f75b60af7733253ad0d67b12382a102cb4ff",
}


class VoiceError(Exception):
    """An error with a fixed, user-facing message, never containing reply text."""


def model_files(lookup):
    """Check the local files before passing paths to the model loaders."""
    paths = {}
    for name, expected in FILES.items():
        path = lookup(REPO, name, revision=REVISION, cache_dir=str(CACHE))
        if not isinstance(path, str) or not Path(path).is_file():
            raise VoiceError(f"Missing local Kokoro file: {name}")
        digest = hashlib.sha256()
        with open(path, "rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
        if digest.hexdigest() != expected:
            raise VoiceError(f"Invalid Kokoro file: {name}. Verify the local download.")
        paths[name] = path
    return paths


def prepare():
    """Explicit Terminal setup only. The app always starts in offline mode."""
    from functools import partial
    from huggingface_hub import hf_hub_download
    model_files(partial(hf_hub_download, token=False))
    print("Verified the Kokoro model, configuration and Heart voice.")


def diagnostic(stage, error):
    # Library exception messages can include the entire submitted reply.
    if isinstance(error, VoiceError):
        return str(error)
    return f"Kokoro {stage} failed ({type(error).__name__})."


def phrases(text):
    """Yield a short opening and bounded follow-ups, preferring natural pauses."""
    start = 0
    while start < len(text):
        words, chars = (11, 90) if start == 0 else (17, 130)
        end = pause = start
        for i, token in enumerate(re.finditer(r"\S+", text[start:start+chars+1]), 1):
            if token.end() > chars:
                if end == start:  # Long unbroken token
                    end = start + chars
                break
            end = start + token.end()
            word = token.group().rstrip('”’"\')]}')
            if (word.endswith((".", "!", "?", "…"))
                    and not re.fullmatch(r"(?:Dr|Mr|Ms|Mrs|Prof|St|e\.g|i\.e|[A-Z])\.", word)):
                pause = end
                break
            if i >= 5 and word.endswith((",", ":", ";", "—")):
                pause = end
            if i == words:
                break
        if end == start:
            break
        if pause > start and end < len(text):
            end = pause
        yield text[start:end], end / len(text)
        start = end
        while start < len(text) and text[start].isspace():
            start += 1


def load_voice():
    # Configure libraries before importing them. The app inherits a minimal PATH.
    os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1",
                      HF_HUB_DISABLE_TELEMETRY="1", OMP_NUM_THREADS="4",
                      TOKENIZERS_PARALLELISM="false")
    for prefix in (Path("/opt/homebrew"), Path("/usr/local")):
        library = prefix / "lib/libespeak-ng.dylib"
        if library.is_file():
            os.environ["PATH"] = f"{prefix}/bin:{os.environ.get('PATH', os.defpath)}"
            os.environ["PHONEMIZER_ESPEAK_LIBRARY"] = str(library)
            os.environ["ESPEAK_DATA_PATH"] = str(prefix / "share/espeak-ng-data")
            break

    import torch
    torch.set_num_threads(4)
    torch.set_num_interop_threads(1)
    import numpy as np
    import spacy
    from huggingface_hub import try_to_load_from_cache
    from kokoro import KModel, KPipeline

    # Misaki would otherwise invoke spaCy's downloader on first use.
    if not spacy.util.is_package("en_core_web_sm"):
        raise VoiceError("Missing local English data (en_core_web_sm).")
    paths = model_files(try_to_load_from_cache)
    voice = paths["voices/af_heart.pt"]
    model = KModel(repo_id=REPO, config=paths["config.json"],
                   model=paths["kokoro-v1_0.pth"]).to("cpu").eval()
    pipeline = KPipeline(lang_code="a", repo_id=REPO, model=model, device="cpu")
    pipeline.load_voice(voice)

    @torch.inference_mode()
    def synthesize(text, speed):
        for phrase, progress in phrases(text):
            for result in pipeline(phrase, voice=voice, speed=speed, split_pattern=None):
                audio = result.audio
                if audio is None or not audio.numel():
                    continue
                samples = audio.detach().cpu().numpy()
                if not np.isfinite(samples).all():
                    raise VoiceError("Kokoro returned invalid audio.")
                pcm = (np.clip(samples, -1, 1) * 32767).astype("<i2")
                yield pcm.tobytes(), progress

    return synthesize


def serve(synthesize, lines, emit):
    # Pull one chunk per request. The player controls the amount of look-ahead.
    active = stream = None
    emit({"event": "ready"})
    for line in lines:
        request = None
        try:
            command = json.loads(line)
            if not isinstance(command, dict) or type(command.get("id")) is not int:
                raise ValueError()
            request = command["id"]
            op = command["op"]
            if op == "speak":
                active = stream = None
                text = " ".join(command["text"].split())
                speed = float(command.get("speed", 1))
                if not text or not math.isfinite(speed) or not 0.7 <= speed <= 1.4:
                    raise VoiceError("Check the reply and speech speed.")
                active = request
                stream = synthesize(text, speed)
            elif request != active:
                continue
            elif op == "stop":
                active = stream = None
                continue
            elif op != "next":
                raise ValueError()
            item = next(stream, None)
            if item is None:
                active = stream = None
                if op == "speak":
                    raise VoiceError("No audio. Try English text or another voice.")
                result = {"event": "done", "id": request}
            else:
                pcm, progress = item
                result = {"event": "audio", "id": request, "progress": progress,
                          "pcm": base64.b64encode(pcm).decode("ascii")}
        except Exception as error:
            if request == active:
                active = stream = None
            result = {"event": "error", "id": request, "message": diagnostic("speech", error)}
        emit(result)


def main():
    # Native libraries may print warnings or include input text in diagnostics.
    # Give the protocol its own pipe handle and discard third-party output.
    with os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1) as output:
        with open(os.devnull, "w") as sink:
            os.dup2(sink.fileno(), 1)
            os.dup2(sink.fileno(), 2)

        def emit(data):
            output.write(json.dumps(data, separators=(",", ":")) + "\n")

        try:
            synthesize = load_voice()
        except Exception as error:
            emit({"event": "error", "id": None, "message": diagnostic("load", error)})
            return 1
        serve(synthesize, sys.stdin.buffer, emit)
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--prepare"]:
        prepare()
    elif sys.argv[1:] == ["--check"]:
        synthesize = load_voice()
        pcm, _ = next(synthesize("DiveSpeak is ready.", 1.0))
        if not any(pcm):
            raise VoiceError("Kokoro generated silence.")
        print(f"CPU check passed. Generated {len(pcm) / 48000:.2f} seconds of speech.")
    elif len(sys.argv) == 1:
        sys.exit(main())
    else:
        sys.exit("Usage: kokoro_worker.py [--prepare | --check]")
