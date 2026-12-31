import json
import unittest
from pathlib import Path

from check_data import check_units
from extract_global_success import build_grade, find_blank, parse_sentences, parse_titles, parse_words

SCHEMA = json.loads(
    (Path(__file__).parents[1] / "schema" / "unit.schema.json").read_text(encoding="utf-8")
)
WORDS = "export const G1: string[] = [\n  // 1\n  `ball|quả bóng|🏀|toy\nice cream|kem|🍦|food`,\n];\n"
TITLES = "export const UNIT_TITLES = {\n  1: [\n    'Children\\'s park',\n  ],\n};\n"
SENTENCES = "## 1\nball|I have a ball.|Tớ có bóng.\nice cream|Ice cream is cold.|Kem lạnh.\n"


def build(sentences=SENTENCES):
    return build_grade(1, parse_words(WORDS), parse_titles(TITLES)[1], parse_sentences(sentences))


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


if __name__ == "__main__":
    unittest.main()
