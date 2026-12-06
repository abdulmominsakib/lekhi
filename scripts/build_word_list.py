#!/usr/bin/env python3
"""Write Lekhi/Resources/words.txt: every word in riti's dictionary.json, one
per line, sorted by UTF-8 bytes.

Voice typing asks "is this a real word?" for the readings riti offers, and
riti has no lookup of its own. The keyboard maps this file and binary-searches
the bytes, so the check costs no memory. Run again whenever dictionary.json
changes:

    python3 scripts/build_word_list.py
"""
import json
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
resources = root / "Lekhi" / "Resources"
groups = json.loads((resources / "dictionary.json").read_text(encoding="utf-8"))
words = {w for group in groups.values() for w in group if w and "\n" not in w}
encoded = sorted(w.encode("utf-8") for w in words)
(resources / "words.txt").write_bytes(b"\n".join(encoded) + b"\n")
print(f"words.txt: {len(encoded)} words")
