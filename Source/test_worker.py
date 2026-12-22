"""Offline protocol tests. Run python3 -B test_worker.py in this folder."""

import base64
import json
import unittest

from kokoro_worker import phrases, serve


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


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.events = []
        self.calls = []

    def synthesize(self, text, speed):
        self.calls.append((text, speed))
        if text == "empty":
            return
        if text == "private":
            raise RuntimeError("private")
        yield b"\x01\x00", 0.25
        self.calls.append("resumed")
        yield b"\xff\xff", 1.0

    def run_commands(self, *commands):
        serve(self.synthesize, map(json.dumps, commands), self.events.append)
        self.assertEqual(self.events.pop(0), {"event": "ready"})
        return [(e["event"], e["id"]) for e in self.events]

    def test_only_one_chunk_per_request(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": " Hey,\nthere! ", "speed": 1.15},
            {"id": 1, "op": "next"},
            {"id": 1, "op": "next"},
            {"id": 1, "op": "next"})
        self.assertEqual(result, [("audio", 1), ("audio", 1), ("done", 1)])
        self.assertEqual(self.calls, [("Hey, there!", 1.15), "resumed"])
        self.assertEqual(base64.b64decode(self.events[0]["pcm"]), b"\x01\x00")
        self.assertEqual(self.events[1]["progress"], 1.0)

    def test_cancel_and_replace(self):
        result = self.run_commands(
            {"id": 1, "op": "speak", "text": "one"},
            {"id": 2, "op": "speak", "text": "two"},
            {"id": 1, "op": "next"},
            {"id": 1, "op": "stop"},
            {"id": 2, "op": "next"},
            {"id": 2, "op": "stop"},
            {"id": 2, "op": "next"},
            {"id": 3, "op": "speak", "text": "three"})
        self.assertEqual(result, [("audio", 1), ("audio", 2), ("audio", 2), ("audio", 3)])
        self.assertEqual(self.calls, [("one", 1), ("two", 1), "resumed", ("three", 1)])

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
