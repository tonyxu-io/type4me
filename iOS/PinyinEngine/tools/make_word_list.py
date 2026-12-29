#!/usr/bin/env python3
"""Makes the engine's word list from Wanxiang (words) and AOSP (characters).

    make_word_list.py --wanxiang DIR --aosp rawdict_utf16_65105_freq.txt \
        --characters valid_utf16.txt --idioms THUOCL_chengyu.txt \
        --words 150000 --out words.tsv --raw words.utf16

Words and their readings come from Wanxiang's jichu.dict.yaml, most frequent
first. Single characters keep AOSP's readings and frequencies: Wanxiang counts
characters and words on different scales, and the engine needs one scale.

Its corpus also counts phrases like 就做 mostly as two words, which leaves them
behind rarer nouns like 久坐. `lifted` makes up for that.

It also all but misses some common words (协会, 道德, 火车站) and keeps places in
a file of their own (江苏, 郑州). `missed` takes those from AOSP's list, in place
of the rarest words.

Neither corpus has much use for most idioms and sayings (夏虫不可语冰,
近水楼台先得月), so the cut drops them, and pieces like 下冲不可以并 take their
place. `idioms` keeps every one that THUOCL lists, on top of the other words.
"""
import argparse
import heapq
import unicodedata

MAX_LENGTH = 8  # kMaxLemmaSize
TONES = {"\u0300", "\u0301", "\u0304", "\u030c"}
ADVERBS = set("就都也还再又才先在没别要想会能来")
VERBS = set("做说看去来买卖吃喝走用写问学给等打听找搞讲谈玩睡带拿放换改开关发送叫聊住坐回到试弄")
LIFT = 1.8
MISSED = 200  # AOSP frequency from which a word belongs in the list
VULGAR = set("鸡巴 杂种".split())


def lifted(text, frequency):
    """就做, 再说, 没吃: what people say all day, by a rule instead of a list."""
    is_phrase = len(text) == 2 and text[0] in ADVERBS and text[1] in VERBS
    return frequency * LIFT if is_phrase else frequency


def plain(syllable):
    """lǜ -> lv, zhōng -> zhong, lüè -> lue (the spellings AOSP uses)."""
    text = "".join(c for c in unicodedata.normalize("NFD", syllable) if c not in TONES)
    text = unicodedata.normalize("NFC", text).replace("ü", "v")
    return {"lve": "lue", "nve": "nue"}.get(text, text)


def wanxiang_entries(path):
    in_body = False
    with open(path, encoding="utf-8") as file:
        for line in file:
            line = line.rstrip("\r\n")
            if not in_body:
                in_body = line == "..."
                continue
            parts = line.split("\t")
            if len(parts) >= 3 and parts[2].isdigit():
                yield parts[0], parts[1], int(parts[2])


def missed(aosp_words, known, listed):
    """Common in AOSP's corpus of 2009, and still a word to Wanxiang. AOSP alone
    also has scraps of sentences and the names and slogans of its day."""
    return [(text, reading, frequency) for text, reading, frequency in aosp_words
            if frequency >= MISSED and (text, reading) in known
            and (text, reading) not in listed and text not in VULGAR]


def idioms(path, best, listed):
    """Set phrases, whatever their frequency, in the way each is mostly read."""
    with open(path, encoding="utf-8") as file:
        wanted = {line.split()[0] for line in file if line.strip()}
    readings = {}
    for (text, reading), weight in best.items():
        if text in wanted:
            readings[text] = max(readings.get(text, (0, "")), (weight, reading))
    have = {text for text, _ in listed}
    return sorted((text, reading) for text, (_, reading) in readings.items() if text not in have)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wanxiang", required=True)
    parser.add_argument("--aosp", required=True)
    parser.add_argument("--characters", required=True)
    parser.add_argument("--idioms", required=True, help="THUOCL_chengyu.txt")
    parser.add_argument("--words", type=int, default=150_000)
    parser.add_argument("--word-share", type=float, default=4.0,
                        help="total frequency of all words over that of all characters")
    parser.add_argument("--out", required=True, help="readable list, UTF-8")
    parser.add_argument("--raw", required=True, help="the same list as the builder reads it")
    args = parser.parse_args()

    with open(args.characters, encoding="utf-16") as file:
        valid = set(file.read())
    characters, aosp_words, syllables = [], [], set()
    with open(args.aosp, encoding="utf-16") as file:
        for line in file:
            text, frequency, _, *reading = line.split()
            syllables.update(reading)
            if len(text) == 1:
                characters.append((text, reading[0], float(frequency)))
            else:
                aosp_words.append((text, " ".join(reading), float(frequency)))

    def usable(name):
        for text, reading, weight in wanxiang_entries(f"{args.wanxiang}/{name}.dict.yaml"):
            if not 2 <= len(text) <= MAX_LENGTH or weight <= 0 or not valid.issuperset(text):
                continue
            spelled = tuple(plain(s) for s in reading.split())
            if len(spelled) == len(text) and syllables.issuperset(spelled):
                yield (text, " ".join(spelled)), weight

    best = {}
    for key, weight in usable("jichu"):
        best[key] = max(best.get(key, 0), weight)
    known = best.keys() | {key for key, _ in usable("diming")}
    words = heapq.nsmallest(args.words, ((-w, *k) for k, w in best.items()))

    scale = args.word_share * sum(c[2] for c in characters) / -sum(w[0] for w in words)
    extra = missed(aosp_words, known, {(text, reading) for _, text, reading in words})
    del words[max(0, args.words - len(extra)):]
    sayings = idioms(args.idioms, best, {(t, r) for t, r, _ in extra} | {(t, r) for _, t, r in words})
    rows = characters + extra
    rows += [(text, reading, lifted(text, -weight * scale)) for weight, text, reading in words]
    rarest = -words[-1][0] * scale
    rows += [(text, reading, rarest) for text, reading in sayings]
    with open(args.out, "w", encoding="utf-8") as listing, \
            open(args.raw, "w", encoding="utf-16") as raw:
        for text, reading, frequency in rows:
            listing.write(f"{text}\t{reading}\t{frequency:.2f}\n")
            raw.write(f"{text} {frequency:.6f} 0 {reading}\n")
    print(f"{len(characters)} characters, {len(words)} words, {len(extra)} from AOSP, {len(sayings)} idioms, rarest weight {-words[-1][0]}")


if __name__ == "__main__":
    main()
