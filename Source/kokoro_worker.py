"""DiveSpeak's persistent CPU synthesizer. Only protocol messages go to stdout."""

import base64
import hashlib
from itertools import accumulate
import json
import math
import os
from pathlib import Path
import re
import sys


REPO = "hexgrad/Kokoro-82M"
REVISION = "f3ff3571791e39611d31c381e3a41a3af07b4987"
HEART = "af_heart"
XIAOXIAO = "zf_xiaoxiao"
ZH_PATH = Path.home() / "Library/Application Support/DiveSpeak/voices/zf_xiaoxiao.pt"
ZH_SHA256 = "cfaf6f2ded1ee56f1ff94fcd2b0e6cdf32e5b794bdc05b44e7439d44aef5887c"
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


def verify_xiaoxiao(data):
    if hashlib.sha256(data).hexdigest() != ZH_SHA256:
        raise VoiceError("Invalid Xiaoxiao voice. Check the official voice file.")


def prepare_xiaoxiao():
    """Explicit setup only. No Hub account, implicit token or model download."""
    import tempfile
    import urllib.request

    if ZH_PATH.exists():
        verify_xiaoxiao(ZH_PATH.read_bytes())
        return

    class HubRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            from urllib.parse import urlsplit
            target = urlsplit(newurl)
            if target.scheme != "https" or not (target.hostname == "huggingface.co"
                    or (target.hostname or "").endswith((".hf.co", ".huggingface.co"))):
                raise VoiceError("Unexpected voice download location.")
            return super().redirect_request(req, fp, code, msg, headers, newurl)

    url = f"https://huggingface.co/{REPO}/resolve/{REVISION}/voices/zf_xiaoxiao.pt"
    try:
        with urllib.request.build_opener(HubRedirect()).open(url, timeout=30) as response:
            data = response.read(1024 * 1024)
    except OSError as error:
        raise VoiceError("Could not download Xiaoxiao from the official Kokoro repository.") from error
    verify_xiaoxiao(data)
    ZH_PATH.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=ZH_PATH.parent) as temporary:
        temporary.write(data)
        temporary.flush()
        os.link(temporary.name, ZH_PATH)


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


def mandarin_phrases(text):
    """No spaces are needed. Stay well below Kokoro's 510 phoneme limit."""
    start = 0
    while start < len(text):
        end = min(len(text), start + (24 if start == 0 else 48))
        pause = re.search(r"[。！？!?…]+[”’」』]*", text[start:end])
        if pause:
            end = start + pause.end()
        elif end < len(text):
            for clause in re.finditer(r"[，、：；,;:]", text[start:end]):
                end = start + clause.end()
        while end < len(text) and text[end] in "。！，？!?…、：；,;: ”’」』":
            end += 1
        yield text[start:end], end / len(text)
        start = end


def segments(text, voice):
    if voice == HEART:
        for phrase, progress in phrases(text):
            yield HEART, phrase, progress
        return
    # Misaki's v1.0 Mandarin frontend leaves Latin text unphonemized. Give
    # embedded English words to Heart while keeping numbers with the speaker.
    runs = []
    for match in re.finditer(r"[A-Za-z]+|[\u3400-\u9fff\uf900-\ufaff\U00020000-\U000323af]+", text):
        language = HEART if match[0].isascii() else XIAOXIAO
        if not runs or runs[-1][1] != language:
            runs.append((match.start() if runs else 0, language))
    if not runs:
        runs.append((0, XIAOXIAO))
    for i, (start, language) in enumerate(runs):
        end = runs[i + 1][0] if i + 1 < len(runs) else len(text)
        part = text[start:end].strip()
        split = mandarin_phrases if language == XIAOXIAO else phrases
        for phrase, progress in split(part):
            yield language, phrase, (start + progress * (end - start)) / len(text)


def utf16_length(text):
    return len(text.encode("utf-16-le")) // 2


def english_times(text, spans, tokens):
    # A displayed word can contain multiple Misaki tokens, e.g. "can't".
    # A one-to-one translation keeps positions intact for non-ASCII text.
    fold = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ’‘", "abcdefghijklmnopqrstuvwxyz''")
    source = text.translate(fold)
    times = [None] * len(spans)
    cursor = 0
    for token in tokens or ():
        word = token.text.translate(fold)
        left = source.find(word, cursor)
        if left < 0 or not word:
            continue
        cursor = left + len(word)
        if token.start_ts is None or token.end_ts is None:
            continue
        for i, (start, end) in enumerate(spans):
            if start < cursor and left < end:
                first = times[i][0] if times[i] else float(token.start_ts)
                times[i] = (first, float(token.end_ts))
    return times


def mandarin_times(result, vocab):
    # Kokoro 1.0 has no Mandarin tokens. Misaki separates Jieba words by
    # spaces in the phonemes. Only symbols in KModel.vocab receive frames.
    phones = "".join(c for c in result.phonemes if c in vocab)
    frames = result.pred_dur.tolist()
    if len(frames) != len(phones) + 2:
        return []
    # Mirror KPipeline.join_timestamps: 40 frames/s, three-frame lead trim.
    edges = list(accumulate(frames[1:-1], initial=max(0, frames[0] - 3)))
    return [(edges[m.start()] / 40, edges[m.end()] / 40)
            for m in re.finditer(r'[^ ;:,.!?—…"()“”]+', phones)]


def word_timings(text, offset, duration, language, result, vocab):
    """Absolute UTF-16 ranges, with seconds relative to this PCM buffer."""
    pattern = r"\d+(?:[.,]\d+)+|\w[\w\u0300-\u036f]*(?:['’-]\w+)*"
    if language == XIAOXIAO:
        pattern = r"\d+(?:[.,]\d+)*|\w"
    spans = [m.span() for m in re.finditer(pattern, text)]
    times = []
    try:
        if language == XIAOXIAO:
            import jieba
            spans = [(a, b) for word, a, b in jieba.tokenize(text) if any(c.isalnum() for c in word)]
            times = mandarin_times(result, vocab)
        else:
            times = english_times(text, spans, result.tokens)
    except (ImportError, AttributeError, TypeError, ValueError, RuntimeError):
        # Timing metadata is optional. Audio still plays without it.
        pass
    if len(times) != len(spans):
        times = [None] * len(spans)

    # Fill only unaligned words between valid anchors, e.g. normalized
    # numbers. Keep longer words highlighted longer and allow for pauses.
    previous = 0.0
    pending = 0
    cues = []
    for i, timing in enumerate(times + [(duration, duration)]):
        if timing is None:
            continue
        begin, finish = timing
        if i < len(spans):
            if not (math.isfinite(finish) and previous <= begin < finish and begin < duration):
                continue
            finish = min(finish, duration)
        if i > pending and previous < begin:
            weights = [b - a + 1 + (2 if b < len(text) and text[b] in ",;:.!?，。！？；：" else 0)
                       for a, b in spans[pending:i]]
            scale = (begin - previous) / sum(weights)
            for j, weight in enumerate(weights, pending):
                end = begin if j == i - 1 else previous + scale * weight
                cues.append((j, previous, end))
                previous = end
        if i < len(spans):
            cues.append((i, begin, finish))
        pending = i + 1
        previous = finish
    return [{"start": offset + utf16_length(text[:spans[i][0]]),
             "end": offset + utf16_length(text[:spans[i][1]]),
             "time": begin, "until": finish} for i, begin, finish in cues]


def pipelines(factory, model, heart_path, zh_path):
    def load(code, path):
        pipeline = factory(lang_code=code, repo_id=REPO, model=model, device="cpu")
        pipeline.load_voice(path)
        return pipeline, path

    voices = {HEART: load("a", heart_path)}
    try:
        verify_xiaoxiao(zh_path.read_bytes())
        voices[XIAOXIAO] = load("z", str(zh_path))
    except Exception as error:
        # The Mandarin frontend is optional. Never take Heart down with it.
        return voices, diagnostic("Mandarin setup", error)
    return voices, None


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
    voices, zh_error = pipelines(KPipeline, model, voice, ZH_PATH)

    @torch.inference_mode()
    def synthesize(text, speed, speaker=HEART):
        if speaker not in voices:
            raise VoiceError("Xiaoxiao is unavailable. Use Speech → Set Up Mandarin.")
        cursor = offset = 0
        for language, phrase, progress in segments(text, speaker):
            pipeline, path = voices[language]
            start = text.index(phrase, cursor)
            offset += utf16_length(text[cursor:start])
            cursor = start + len(phrase)
            consumed = 0
            for result in pipeline(phrase, voice=path, speed=speed, split_pattern=None):
                # The pipeline may split a phrase again at its phoneme limit.
                part = getattr(result, "graphemes", None)
                index = phrase.find(part, consumed) if isinstance(part, str) and part else -1
                if index < 0:
                    index, part = consumed, phrase[consumed:]
                consumed = index + len(part)
                audio = result.audio
                if audio is None or not audio.numel():
                    continue
                samples = audio.detach().cpu().numpy()
                if not np.isfinite(samples).all():
                    raise VoiceError("Kokoro returned invalid audio.")
                pcm = (np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes()
                words = word_timings(part, offset + utf16_length(phrase[:index]),
                                     len(pcm) / 48000, language, result, model.vocab)
                yield pcm, progress, words
            offset += utf16_length(phrase)

    return synthesize, zh_error


def serve(synthesize, lines, emit, mandarin=False):
    # Pull one chunk per request. The player controls the amount of look-ahead.
    active = stream = None
    emit({"event": "ready", "mandarin": mandarin})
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
                speaker = command.get("voice", HEART)
                if speaker not in (HEART, XIAOXIAO) or (speaker == XIAOXIAO and not mandarin):
                    raise VoiceError("That Kokoro voice is unavailable.")
                active = request
                stream = synthesize(text, speed, speaker)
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
                    raise VoiceError("No audio. Check the text or try another voice.")
                result = {"event": "done", "id": request}
            else:
                pcm, progress, words = item
                result = {"event": "audio", "id": request, "progress": progress,
                          "pcm": base64.b64encode(pcm).decode("ascii")}
                if words:
                    result["words"] = words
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
            synthesize, zh_error = load_voice()
        except Exception as error:
            emit({"event": "error", "id": None, "message": diagnostic("load", error)})
            return 1
        serve(synthesize, sys.stdin.buffer, emit, mandarin=zh_error is None)
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--prepare"]:
        prepare()
    elif sys.argv[1:] == ["--prepare-zh"]:
        prepare_xiaoxiao()
        print("Verified the official Kokoro Xiaoxiao voice.")
    elif sys.argv[1:] in (["--check"], ["--check-zh"]):
        synthesize, zh_error = load_voice()
        samples = [(HEART, "DiveSpeak is ready.")]
        if sys.argv[1] == "--check-zh":
            if zh_error:
                sys.exit(zh_error)
            samples += [(XIAOXIAO, "你好，今天好吗？"), (HEART, "Back to English.")]
        for speaker, text in samples:
            pcm = b"".join(chunk for chunk, _, _ in synthesize(text, 1.3, speaker))
            if len(pcm) < 24000 or not any(pcm):
                raise VoiceError("Kokoro generated silence or a clipped sample.")
            print(f"{speaker} CPU check passed. Generated {len(pcm) / 48000:.2f} seconds of speech.")
    elif len(sys.argv) == 1:
        sys.exit(main())
    else:
        sys.exit("Usage: kokoro_worker.py [--prepare | --prepare-zh | --check | --check-zh]")
