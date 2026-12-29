#!/usr/bin/env python3
"""Writes the iOS keyboard's emoji list from Unicode's emoji-test.txt.

    curl -LO https://www.unicode.org/Public/emoji/latest/emoji-test.txt
    python3 scripts/make-ios-emoji-list.py emoji-test.txt iOS/Keyboard/Typing/Resources/emoji.txt

One line per category: its id, a tab, then its emoji separated by spaces.
Emoji newer than Emoji 16, which iOS 26.0 can't all draw, follow in a second
field after another tab, for the keyboard to check on the device.
"""
import re
import sys

DRAWN_BY_IOS_26 = 16.0
GESTURES = {
    "hand-fingers-open", "hand-fingers-partial", "hand-single-finger", "hand-fingers-closed",
    "hands", "hand-prop", "body-parts",
}
CATEGORIES = {
    "Smileys & Emotion": "smileys", "Animals & Nature": "animals", "Food & Drink": "food",
    "Activities": "activities", "Travel & Places": "travel", "Objects": "objects",
    "Symbols": "symbols", "Flags": "flags",
}
ORDER = ["smileys", "gestures", "animals", "food", "activities", "travel", "people", "objects", "symbols", "flags"]
SKIN_TONES = range(0x1F3FB, 0x1F400)

LINE = re.compile(r"^([0-9A-F ]+?)\s*; fully-qualified\s*# \S+ E(\d+\.\d+) ")


def main(source, target):
    lists = {name: ([], []) for name in ORDER}
    group = subgroup = ""
    for line in open(source, encoding="utf-8"):
        if line.startswith("# group: "):
            group = line[9:].strip()
        elif line.startswith("# subgroup: "):
            subgroup = line[12:].strip()
        elif match := LINE.match(line):
            points = [int(point, 16) for point in match[1].split()]
            if any(point in SKIN_TONES for point in points):
                continue
            if group == "People & Body":
                name = "gestures" if subgroup in GESTURES else "people"
            else:
                name = CATEGORIES[group]
            newer = float(match[2]) > DRAWN_BY_IOS_26
            lists[name][newer].append("".join(map(chr, points)))
    with open(target, "w", encoding="utf-8") as out:
        for name in ORDER:
            drawn, newer = lists[name]
            out.write("\t".join([name, " ".join(drawn), " ".join(newer)]) + "\n")
            print(name, len(drawn), len(newer))


if __name__ == "__main__":
    main(*sys.argv[1:])
