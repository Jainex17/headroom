#!/usr/bin/env python3
"""Makes Resources/emoji.tsv from Unicode's own lists. Run it again when a new emoji version comes out.

curl -LO https://unicode.org/Public/17.0.0/emoji/emoji-test.txt
curl -LO https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/cldr-annotations-full/annotations/en/annotations.json
scripts/make-emoji.py emoji-test.txt annotations.json > Resources/emoji.tsv
"""
import json
import re
import sys

TONES = [chr(c) for c in range(0x1F3FB, 0x1F400)]
VARIANT = "\ufe0f"

test, annotations = sys.argv[1:]
words = json.load(open(annotations, encoding="utf-8"))["annotations"]["annotations"]
rows, everything, group = [], set(), ""
for line in open(test, encoding="utf-8"):
    if line.startswith("# group: "):
        group = line[9:].strip()
    match = re.match(r"([0-9A-F ]+?)\s*; fully-qualified\s*# \S+ E([\d.]+) (.+)", line)
    if not match:
        continue
    emoji = "".join(chr(int(code, 16)) for code in match[1].split())
    everything.add(emoji)
    if not any(tone in emoji for tone in TONES):
        rows.append((group, emoji, float(match[2]), match[3].strip()))


def with_tone(emoji):
    return emoji[0] + TONES[0] + emoji[1:].removeprefix(VARIANT)


print("# From Unicode emoji-test.txt and CLDR annotations. License: https://www.unicode.org/license.txt")
print("# emoji, emoji version, 1 if it has skin tones, name, search words")
last = None
for group, emoji, version, name in rows:
    if group != last:
        print(f"= {group}")
        last = group
    entry = words.get(emoji) or words.get(emoji.replace(VARIANT, "")) or {}
    known = set(re.split(r"\W+", name.lower()))
    extra = [w for w in entry.get("default", []) if w.lower() not in known]
    print(emoji, f"{version:g}", int(with_tone(emoji) in everything), name, " ".join(extra), sep="\t")
