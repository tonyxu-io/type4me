#!/usr/bin/env python3
"""Makes test sets for engine_check and the keyboard from the word list.

  make_variants.py accented <pairs> <word|sentences.tsv>   similar sounds swapped
  make_variants.py mistyped <word|sentences.tsv>           one letter hit wrong
  make_variants.py clean word

Lines are "text<TAB>letters<TAB>x,y x,y ...": where each letter was touched,
in key widths from the left edge and rows from the top. Seeded, so a run can
be repeated. `pairs` is the sum of the T4M_FUZZY_ values.
"""
import gzip
import pathlib
import random
import re
import sys

HERE = pathlib.Path(__file__).parent
KEYS = {c: (row_x + i + 0.5, row + 0.5)
        for row, (row_x, line) in enumerate([(0, "qwertyuiop"), (0.5, "asdfghjkl"), (1.5, "zxcvbnm")])
        for i, c in enumerate(line)}
# A key is 39.3 pt wide with its gap and a row is 54 pt high.
ROW = 54 / 39.3
SPREAD = 0.42


def words(count=2000):
    rows = [line.rstrip("\n").split("\t") for line in gzip.open(HERE / "../data/words.tsv.gz", "rt")]
    rows = [(w, r.split(), float(f)) for w, r, f in rows if len(w) >= 2]
    rows.sort(key=lambda row: -row[2])
    # Common words, each once.
    seen, out = set(), []
    for word, reading, _ in rows[:20000]:
        if word not in seen:
            seen.add(word)
            out.append((word, reading))
    return random.sample(out, count)


def syllables():
    return {s for line in gzip.open(HERE / "../data/words.tsv.gz", "rt") for s in line.split("\t")[1].split()}


def split(letters, known):
    """Longest syllables first, backing up when the rest can't be read."""
    letters = letters.lstrip("'")
    if not letters:
        return []
    for size in range(min(6, len(letters)), 0, -1):
        if letters[:size] in known:
            rest = split(letters[size:], known)
            if rest is not None:
                return [letters[:size]] + rest
    return None


def accent(syllable, pairs):
    match = re.match(r"(zh|ch|sh|[zcsnl]?)(.*)", syllable)
    initial, final = match.groups()
    swaps = {"zh": ("z", 1), "z": ("zh", 1), "ch": ("c", 2), "c": ("ch", 2), "sh": ("s", 4), "s": ("sh", 4),
             "n": ("l", 8), "l": ("n", 8)}
    other, bit = swaps.get(initial, (initial, 0))
    if bit & pairs and random.random() < 0.5:
        initial = other
    for short, bit in (("en", 16), ("in", 32)):
        if bit & pairs and random.random() < 0.5:
            if final.endswith(short):
                final += "g"
                break
            if final.endswith(short + "g"):
                final = final[:-1]
                break
    return initial + final


def touch(letter):
    x, y = KEYS[letter]
    return x + random.gauss(0, SPREAD), y + random.gauss(0, SPREAD) / ROW


def key_at(point):
    return min(KEYS, key=lambda k: abs(int(point[1]) - (KEYS[k][1] - 0.5)) * 100 + abs(point[0] - KEYS[k][0]))


def aimed(letter):
    """A touch that lands on the key it was meant for."""
    while True:
        point = touch(letter)
        if 0 <= point[1] < 3 and key_at(point) == letter:
            return point


def missed(letter):
    while True:
        point = touch(letter)
        if 0 <= point[1] < 3 and key_at(point) != letter:
            return point


def main():
    random.seed(20261223)
    kind, *rest = sys.argv[1:]
    pairs = int(rest.pop(0)) if kind == "accented" else 0
    if rest[0] == "word":
        items = words()
    else:
        known = syllables()
        rows = [line.rstrip("\n").split("\t") for line in open(rest[0])]
        items = [(text, split(letters, known)) for text, letters in rows]
    for text, reading in items:
        if reading is None:
            sys.exit(f"can't split {text}")
        letters = "".join(reading)
        if not letters.isalpha() or not letters.isascii():
            continue
        points = None
        if kind == "accented":
            for _ in range(20):
                typed = "".join(accent(s, pairs) for s in reading)
                if typed != letters:
                    break
            else:
                continue
            letters = typed
            points = [aimed(c) for c in letters]
        else:
            points = [aimed(c) for c in letters]
            if kind == "mistyped":
                wrong = random.randrange(len(letters))
                points[wrong] = missed(letters[wrong])
                letters = "".join(key_at(p) for p in points)
        print(text, letters, " ".join(f"{x:.3f},{y:.3f}" for x, y in points), sep="\t")


main()
