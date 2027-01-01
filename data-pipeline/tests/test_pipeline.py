import json
import unittest
from pathlib import Path
from unittest.mock import patch

import generate_audio_tts
from check_data import check_units
from extract_global_success import (
    build_units,
    find_blank,
    number_units,
    parse_ilearn,
    parse_sentences,
    parse_titles,
    parse_words,
)

SCHEMA = json.loads(
    (Path(__file__).parents[1] / "schema" / "unit.schema.json").read_text(encoding="utf-8")
)
WORDS = "export const G1: string[] = [\n  // 1\n  `ball|quả bóng|🏀|toy\nice cream|kem|🍦|food`,\n];\n"
TITLES = "export const UNIT_TITLES = {\n  1: [\n    'Children\\'s park',\n  ],\n};\n"
SENTENCES = "## 1\nball|I have a ball.|Tớ có bóng.\nice cream|Ice cream is cold.|Kem lạnh.\n"


def build(sentences=SENTENCES):
    units = number_units(parse_words(WORDS), parse_titles(TITLES)[1])
    return build_units(1, "gs", "Global Success", units, parse_sentences(sentences))


class PipelineTest(unittest.TestCase):
    def test_builds_a_unit_that_matches_the_schema(self):
        units = build()
        self.assertEqual(units[0]["title"], "Children's park")
        self.assertEqual(units[0]["items"][1]["blank_word"], "Ice cream")
        self.assertEqual(check_units(units, SCHEMA), [])

    def test_missing_or_extra_sentence_fails(self):
        with self.assertRaises(ValueError):
            build("## 1\nball|I have a ball.|x\n")
        with self.assertRaises(ValueError):
            build(SENTENCES + "cat|A cat.|x\n")

    def test_answer_must_appear_exactly_once(self):
        for sentence in ("A football.", "A ball is a ball."):
            with self.assertRaises(ValueError):
                find_blank("ball", sentence)

    def test_duplicate_id_is_reported(self):
        units = build()
        units[0]["items"][1]["id"] = units[0]["items"][0]["id"]
        self.assertIn("gs1_u01_01: trùng id", check_units(units, SCHEMA))

    def test_smart_start_keeps_only_new_words(self):
        rows = [
            {"grade": "1", "unit_number": "0", "unit_title": "Start", "english": w, "vietnamese": "x"}
            for w in ("I.T.", "eraser", "Eraser")
        ]
        units = parse_ilearn(rows, known=["IT"])[1]
        self.assertEqual(units, [(0, "Start", [("eraser", "x")])])
        built = build_units(1, "ss", "i-Learn Smart Start", units, {(0, "eraser"): ("An eraser.", "x")})
        self.assertEqual(check_units(built, SCHEMA), [])

    def test_audio_is_redone_when_the_voice_or_speed_changes(self):
        before = generate_audio_tts.cache_key("ball")
        for name in ("VOICE", "RATE", "PEAK_DB"):
            with patch.object(generate_audio_tts, name, "khác"):
                self.assertNotEqual(generate_audio_tts.cache_key("ball"), before)


if __name__ == "__main__":
    unittest.main()
