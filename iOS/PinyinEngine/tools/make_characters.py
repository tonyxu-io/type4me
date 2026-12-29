#!/usr/bin/env python3
"""Writes Resources/characters.txt: the first stroke of each character from
U+4E00 on, one letter each, and whether it is in everyday use.

1-5 are 一 丨 丿 丶 乛 for a character of GB 2312, the standard set of
simplified Chinese. a-e are the same for any other: traditional forms, variants
and rare ones. - stands for one that Conway's list doesn't have.
"""
import argparse
import re

FIRST, LAST = 0x4E00, 0x9FFF


# Conway's list has every way a character is written, such as (244|424|442) for
# 忄. Where the first one starts with another stroke than the one taught in
# mainland China, this is that stroke, by how the entry starts.
MAINLAND = {
    "(244|424": 4,  # 忄
    "(245|425": 4,  # 门
    "(241|412": 4,  # 丬
    "(1513|3351": 4,  # 户
    "(1|4)": 4,  # 訁
    "(34|43)": 4,  # 半
    "(33|43)": 4,  # 歉
    "(344|434)": 4,  # 义
    "(11|41)": 4,  # 次
    "(1111|4134)": 4,  # 脊
    "(1|3)11": 1,  # 丰 耒
    "(1|3)525": 1,  # 屯
    "(1|3)134": 1,  # 忝
    "(1|3)": 3,  # 舌 反 壬
    "(15|35": 3,  # 匕
    "(25251|35351)": 3,  # 册
    "(15123211|32111512)": 3,  # 舆
    "(25343211|32112534)": 3,  # 盥
    "(251123211|": 3,  # 爨
    "(1523211|": 3,  # 與
    "(2512513211|": 3,  # 興
    "(35|53)5425221": 5,  # 盈
    "(35|53)521": 5,  # 孕
    "(35|53)234": 5,  # 尕
    "(35|53)254": 5,  # 皮
    "(15|52": 5,  # 函 亟
    "(25|52)": 5,  # 收
    "(252|522)": 5,  # 出
    "(251|512)": 5,  # 遐
    "(251|351|512)": 5,  # 迅
}
# Entries that start like the ones above but aren't written like them.
EXCEPTIONS = {"乃": 5, "色": 3}


def first_stroke(character, sequence):
    if character in EXCEPTIONS:
        return EXCEPTIONS[character]
    for start, stroke in MAINLAND.items():
        if sequence.startswith(start):
            return stroke
    return int(re.search(r"[1-5]", sequence).group())


def is_standard(character):
    try:
        return len(character.encode("gb2312")) == 2
    except UnicodeEncodeError:
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strokes", required=True, help="codepoint-character-sequence.txt of Conway Stroke Data")
    parser.add_argument("--out", required=True)
    options = parser.parse_args()

    strokes = {}
    for line in open(options.strokes, encoding="utf-8"):
        match = re.match(r"U\+([0-9A-F]+)!?\t.[\^*]?\t([1-5|()\\]+)$", line.rstrip("\n"))
        if match:
            strokes[int(match[1], 16)] = first_stroke(chr(int(match[1], 16)), match[2])

    table = ""
    for code in range(FIRST, LAST + 1):
        stroke = strokes.get(code)
        standard = is_standard(chr(code))
        if stroke is None and standard:
            raise SystemExit(f"no strokes for {chr(code)}")
        table += "-" if stroke is None else ("12345" if standard else "abcde")[stroke - 1]
    with open(options.out, "w", encoding="ascii", newline="") as out:
        out.write(table)


if __name__ == "__main__":
    main()
