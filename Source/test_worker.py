"""Offline protocol tests. Run python3 -B test_worker.py in this folder."""

import base64
import hashlib
import json
import math
import os
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, Mock, call, patch

import kokoro_worker as worker
from kokoro_worker import HEART, XIAOXIAO, phrases, segments, serve, word_timings

SAMPLE = "你好，今天好吗？"


class ChunkTests(unittest.TestCase):
    def test_natural_boundaries(self):
        text = 'Dr. Patel measured 3.5 metres. “Are we ready?” Yes!'
        parts = list(phrases(text))
        self.assertEqual([p for p, _ in parts],
                         ["Dr. Patel measured 3.5 metres.", "“Are we ready?”", "Yes!"])
        self.assertEqual(parts[-1][1], 1.0)

    def test_long_reply_with_clause_and_no_trailing_punctuation(self):
        clause = "Please keep this sentence together,"
        text = clause + " and then " + " ".join(["another word"] * 120)
        parts = list(phrases(text))
        self.assertEqual(parts[0][0], clause)
        self.assertEqual(" ".join(part for part, _ in parts), text)
        self.assertTrue(all(len(p.split()) <= 17 and len(p) <= 130 for p, _ in parts))
        self.assertEqual([x for _, x in parts], sorted(set(x for _, x in parts)))

    def test_no_empty_chunks_or_lost_long_tokens(self):
        self.assertEqual(list(phrases("")), [])
        token = "a" * 1024
        parts = list(phrases(token))
        self.assertEqual("".join(p for p, _ in parts), token)
        self.assertLessEqual(len(parts[0][0]), 90)

    def test_mandarin_without_word_spaces(self):
        boundary = "你" * 24 + "。"
        self.assertEqual(list(segments(boundary, XIAOXIAO)), [(XIAOXIAO, boundary, 1.0)])
        text = SAMPLE + "早上好，" + "今天很适合出去散步" * 30 + "。"
        chunks = list(segments(text, XIAOXIAO))
        self.assertEqual(chunks[0][:2], (XIAOXIAO, SAMPLE))
        self.assertEqual(chunks[1][1], "早上好，")
        self.assertEqual("".join(s for _, s, _ in chunks), text)
        self.assertTrue(all(v == XIAOXIAO and 0 < len(s) <= 48 for v, s, _ in chunks))
        progress = [p for _, _, p in chunks]
        self.assertEqual(progress, sorted(set(progress)))
        self.assertEqual(progress[-1], 1.0)

    def test_mixed_language_runs(self):
        parts = list(segments("今天是2026年。 Hello world! 再见。", XIAOXIAO))
        self.assertEqual([(v, s) for v, s, _ in parts], [
            (XIAOXIAO, "今天是2026年。"), (HEART, "Hello world!"), (XIAOXIAO, "再见。")])
        self.assertLess(parts[0][2], parts[1][2])
        self.assertLess(parts[1][2], parts[2][2])
        self.assertEqual(parts[-1][2], 1.0)


class TimingTests(unittest.TestCase):
    def test_english_repeats_contractions_and_utf16(self):
        def token(text, start, end):
            return SimpleNamespace(text=text, start_ts=start, end_ts=end)

        result = SimpleNamespace(tokens=[
            token("we", .1, .3), token(",", .3, .4), token("We", .4, .6),
            token("ca", .6, .7), token("n't", .7, 1.1)])
        self.assertEqual(word_timings("🌤 We, we can’t!", 3, 1., HEART, result, {}), [
            {"start": 6, "end": 8, "time": .1, "until": .3},
            {"start": 10, "end": 12, "time": .4, "until": .6},
            {"start": 13, "end": 18, "time": .6, "until": 1.}])

    def test_missing_english_word_preserves_valid_anchors(self):
        result = SimpleNamespace(tokens=[SimpleNamespace(text="one", start_ts=.1, end_ts=.3),
                                         SimpleNamespace(text="two", start_ts=.8, end_ts=.9)])
        cues = word_timings("one small a two", 0, 1., HEART, result, {})
        self.assertEqual(cues[0]["time"], .1)
        self.assertEqual(cues[1]["time"], .3)
        self.assertGreater(cues[1]["until"], .55)
        self.assertEqual(cues[2]["until"], .8)
        self.assertEqual(cues[3]["until"], .9)

    def test_corrupt_metadata_falls_back_without_invalid_times(self):
        result = SimpleNamespace(tokens=[SimpleNamespace(text="sun", start_ts=0., end_ts=math.nan),
                                         SimpleNamespace(text="rain", start_ts=-1., end_ts=.2)])
        cues = word_timings("sun rain", 0, 1., HEART, result, {})
        self.assertEqual(len(cues), 2)
        self.assertTrue(0 < cues[0]["until"] == cues[1]["time"] < 1)
        self.assertEqual(cues[-1]["until"], 1.)

    def test_mandarin_frames_and_pauses(self):
        # Ignore an out-of-vocabulary symbol before counting model frames.
        result = SimpleNamespace(phonemes="ni*, jin h ma?", pred_dur=Mock())
        result.pred_dur.tolist.return_value = [5, 2, 4, 3, 1, 2, 3, 2, 1, 4, 1, 3, 3, 2, 8]
        tokenizer = Mock()
        tokenizer.tokenize.return_value = [("你好", 0, 2), ("，", 2, 3), ("今天", 3, 5),
                                           ("好", 5, 6), ("吗", 6, 7), ("？", 7, 8)]
        with patch.dict("sys.modules", jieba=tokenizer):
            cues = word_timings(SAMPLE, 7, 1.1, XIAOXIAO, result, set("ni, jhma?"))
        self.assertEqual(cues, [
            {"start": 7, "end": 9, "time": .05, "until": .2},
            {"start": 10, "end": 12, "time": .3, "until": .475},
            {"start": 12, "end": 13, "time": .5, "until": .6},
            {"start": 13, "end": 14, "time": .625, "until": .775}])

    def test_mandarin_number_mismatch_keeps_ranges_in_bounds(self):
        tokenizer = Mock()
        tokenizer.tokenize.return_value = [("明年", 0, 2), ("2027", 2, 6)]
        result = SimpleNamespace(phonemes="a b c", pred_dur=Mock())
        result.pred_dur.tolist.return_value = [4] * 7
        with patch.dict("sys.modules", jieba=tokenizer):
            cues = word_timings("明年2027", 0, 1.3, XIAOXIAO, result, set("abc "))
        self.assertEqual([(w["start"], w["end"]) for w in cues], [(0, 2), (2, 6)])
        self.assertGreater(cues[0]["until"], 0)
        self.assertEqual(cues[0]["until"], cues[1]["time"])
        self.assertEqual(cues[1]["until"], 1.3)


class PipelineTests(unittest.TestCase):
    def setUp(self):
        # Use an in-memory voice fixture. No access to the actual model cache.
        self.asset = b"synthetic voice"
        self.path = Path("voices/zf_xiaoxiao.pt")
        digest = patch.object(worker, "ZH_SHA256", hashlib.sha256(self.asset).hexdigest())
        digest.start()
        self.addCleanup(digest.stop)
        read = patch.object(Path, "read_bytes", return_value=self.asset)
        self.read = read.start()
        self.addCleanup(read.stop)

    def test_warm_model_and_speed_shared_between_languages(self):
        modules = {name: MagicMock() for name in
                   ("torch", "numpy", "spacy", "kokoro", "huggingface_hub", "jieba")}
        modules["jieba"].tokenize.return_value = [("你好", 0, 2), ("今天", 3, 5), ("好吗", 5, 7)]
        modules["torch"].inference_mode.return_value = lambda fn: fn
        scaled = modules["numpy"].clip.return_value.__mul__.return_value
        scaled.astype.return_value.tobytes.return_value = b"\x01\x00"
        factory = modules["kokoro"].KPipeline
        english, chinese = Mock(), Mock()
        factory.side_effect = [english, chinese]
        english.return_value = chinese.return_value = [Mock(tokens=None, phonemes="", pred_dur=None)]
        paths = {name: name for name in worker.FILES}
        with patch.dict("sys.modules", modules), patch.dict(os.environ), \
                patch.object(Path, "is_file", return_value=False), \
                patch.object(worker, "model_files", return_value=paths), \
                patch.object(worker, "ZH_PATH", self.path):
            synthesize, error = worker.load_voice()
            self.assertIsNone(error)
            self.assertEqual(os.environ["HF_HUB_OFFLINE"], "1")
            self.assertEqual(os.environ["TRANSFORMERS_OFFLINE"], "1")
            chunks = list(synthesize("🌤 Hi. " + SAMPLE + " Back.", 1.3, XIAOXIAO))
            self.assertEqual([pcm for pcm, _, _ in chunks], [b"\x01\x00"] * 3)
            self.assertEqual(chunks[-1][1], 1.0)
            self.assertEqual([[(w["start"], w["end"]) for w in words] for _, _, words in chunks],
                             [[(3, 5)], [(7, 9), (10, 12), (12, 14)], [(16, 20)]])
            self.assertTrue(all(words[0]["time"] == 0 for _, _, words in chunks))
            # An extra split made by Kokoro should not replay the first match.
            english.return_value = [Mock(graphemes="Go", tokens=None) for _ in range(2)]
            split = list(synthesize("Go Go", 1.3))
            self.assertEqual([words[0]["start"] for _, _, words in split], [0, 3])

        constructor = modules["kokoro"].KModel
        constructor.assert_called_once()
        constructor.return_value.to.assert_called_once_with("cpu")
        model = constructor.return_value.to.return_value.eval.return_value
        self.assertEqual(factory.call_args_list,
                         [call(lang_code=c, repo_id=worker.REPO, model=model, device="cpu")
                          for c in ("a", "z")])
        english.load_voice.assert_called_once_with("voices/af_heart.pt")
        chinese.load_voice.assert_called_once_with(str(self.path))
        self.assertEqual(english.call_args_list, [
            call(s, voice="voices/af_heart.pt", speed=1.3, split_pattern=None)
            for s in ("🌤 Hi.", "Back.", "Go Go")])
        chinese.assert_called_once_with(SAMPLE, voice=str(self.path), speed=1.3, split_pattern=None)

    def test_optional_voice_failure_preserves_heart(self):
        for reason in ("missing", "invalid", "import"):
            with self.subTest(reason=reason):
                self.read.side_effect = FileNotFoundError() if reason == "missing" else None
                self.read.return_value = b"damaged" if reason == "invalid" else self.asset
                heart = Mock()
                factory = Mock(side_effect=[heart, ImportError("private path")])
                voices, error = worker.pipelines(factory, object(), "heart.pt", self.path)
                self.assertEqual(voices, {HEART: (heart, "heart.pt")})
                heart.load_voice.assert_called_once_with("heart.pt")
                self.assertEqual(factory.call_count, 2 if reason == "import" else 1)
                self.assertTrue(error)
                self.assertNotIn("private path", error)

    def test_corrupt_download_is_rejected_before_write(self):
        with patch.object(worker, "ZH_PATH") as target, \
                patch("urllib.request.build_opener") as opener:
            target.exists.return_value = False
            response = opener.return_value.open.return_value.__enter__.return_value
            response.read.return_value = b"not the approved voice"
            with self.assertRaisesRegex(worker.VoiceError, "Invalid Xiaoxiao"):
                worker.prepare_xiaoxiao()
            url = f"https://huggingface.co/hexgrad/Kokoro-82M/resolve/{worker.REVISION}"
            self.assertEqual(opener.return_value.open.call_args[0][0], url + "/voices/zf_xiaoxiao.pt")
            target.parent.mkdir.assert_not_called()


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.events = []
        self.calls = []

    def synthesize(self, text, speed, voice):
        self.calls.append((text, speed, voice))
        if text == "empty":
            return
        if text == "private":
            raise RuntimeError("private")
        yield b"\x01\x00", 0.25, [{"start": 0, "end": 3, "time": 0., "until": 1 / 24000}]
        self.calls.append("resumed")
        yield b"\xff\xff", 1.0, []

    def run_commands(self, *commands, mandarin=False):
        serve(self.synthesize, map(json.dumps, commands), self.events.append, mandarin=mandarin)
        self.assertEqual(self.events.pop(0), {"event": "ready", "mandarin": mandarin})
        return [(e["event"], e["id"]) for e in self.events]

    def test_only_one_chunk_per_request(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": " Hey,\nthere! ", "speed": 1.15},
            {"id": 1, "op": "next"},
            {"id": 1, "op": "next"},
            {"id": 1, "op": "next"})
        self.assertEqual(result, [("audio", 1), ("audio", 1), ("done", 1)])
        self.assertEqual(self.calls, [("Hey, there!", 1.15, HEART), "resumed"])
        self.assertEqual(base64.b64decode(self.events[0]["pcm"]), b"\x01\x00")
        self.assertEqual(self.events[0]["words"], [
            {"start": 0, "end": 3, "time": 0., "until": 1 / 24000}])
        self.assertNotIn("Hey", json.dumps(self.events))
        self.assertNotIn("words", self.events[1])
        self.assertEqual(self.events[1]["progress"], 1.0)

    def test_cancel_and_replace(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": "one"},
            {"id": 2, "op": "speak", "text": SAMPLE, "voice": XIAOXIAO, "speed": 1.3},
            {"id": 1, "op": "next"},
            {"id": 1, "op": "stop"},
            {"id": 2, "op": "next"},
            {"id": 2, "op": "stop"},
            {"id": 2, "op": "next"},
            {"id": 3, "op": "speak", "text": "three", "speed": 1.3}, mandarin=True)
        self.assertEqual(result, [("audio", 1), ("audio", 2), ("audio", 2), ("audio", 3)])
        self.assertEqual(self.calls, [("one", 1, HEART), (SAMPLE, 1.3, XIAOXIAO),
                                     "resumed", ("three", 1.3, HEART)])

    def test_stop_before_next_mandarin_chunk(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": SAMPLE, "voice": XIAOXIAO},
            {"id": 1, "op": "stop"},
            {"id": 1, "op": "next"},
            {"id": 2, "op": "speak", "text": "Back"}, mandarin=True)
        self.assertEqual(result, [("audio", 1), ("audio", 2)])
        self.assertEqual(self.calls, [(SAMPLE, 1, XIAOXIAO), ("Back", 1, HEART)])

    def test_reject_unknown_or_unavailable_voice_and_recover(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": SAMPLE, "voice": XIAOXIAO},
            {"id": 2, "op": "speak", "text": SAMPLE, "voice": "other.pt"},
            {"id": 3, "op": "speak", "text": "Back", "voice": HEART})
        self.assertEqual(result, [("error", 1), ("error", 2), ("audio", 3)])
        self.assertEqual(self.calls, [("Back", 1, HEART)])

    def test_failure_recovery_and_redaction(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": "private"},
            {"id": 2, "op": "speak", "text": "empty"},
            {"id": 3, "op": "speak", "text": "   "},
            {"id": 4, "op": "speak", "text": "invalid", "speed": -1},
            {"id": 5, "op": "speak", "text": "OK"})
        self.assertEqual(result, [("error", i) for i in range(1, 5)] + [("audio", 5)])
        self.assertIn("RuntimeError", self.events[0]["message"])
        self.assertNotIn("private", json.dumps(self.events))


if __name__ == "__main__":
    unittest.main()
