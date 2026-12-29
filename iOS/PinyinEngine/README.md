# Pinyin engine

Turns pinyin letters into Chinese candidates for the iOS keyboard. `PinyinEngine.h` is the whole interface; Swift sees it through `Bridging.h` and `Keyboard/Typing/Core/PinyinDecoder.swift`.

| Path | Contents |
|---|---|
| `aosp/` | The AOSP PinyinIME decoder, modified (below). Compiled into the keyboard |
| `PinyinEngine.{h,cpp}` | C interface to it |
| `Resources/` | `pinyin.dat`, the dictionary, and the notices that must ship with it |
| `data/words.tsv.gz` | The dictionary in readable form: word, reading, frequency |
| `builder/`, `tools/`, `tests/` | Make and check the dictionary on a Mac or Linux. Not in the app |

## Sources

- **Decoder:** [AOSP PinyinIME](https://android.googlesource.com/platform/packages/inputmethods/PinyinIME) at `49aebad1c1cfbbcaa9288ffed5161e79e57c3679`, Apache-2.0.
- **Words:** the 146,212 most frequent in `jichu.dict.yaml` of [Wanxiang](https://github.com/amzxyz/rime-wanxiang) v18.4.2 by amzxyz, CC BY 4.0. `rime-wanxiang-base.zip` has SHA-256 `34f4fcb80f1cb0a4381f360ab10f22492577b0021f7948a1465b5a5b6de17b84`. Ask the author where the corpus came from before a public release.
- **Common words that list misses:** 3,788 from AOSP's own word list (same source and licence as the decoder), for 150,000 in all. Wanxiang ranks 协会, 道德 and 火车站 far too low and keeps places like 江苏 in `diming.dict.yaml`. `make_word_list.py` takes a word whose AOSP frequency is at least 200 and that Wanxiang knows too, in either file; AOSP alone also has scraps and slogans of 2009. A limit of 100 would bring in 11,527 words, many of them such clutter, and got the same 41 of 50 in `sentences.tsv` (39 without any).
- **Idioms:** 6,960 of the 8,519 in [THUOCL](https://github.com/thunlp/THUOCL)'s `data/THUOCL_chengyu.txt` at `f694ce779b2a066bfdff2c71a0bd7cfff81fe1ef` (SHA-256 `c339d5d6e37d4f8ecdcb82f2a02b7fdfc66796f0a5215155f2aff8a77e89a7eb`), MIT. The limit of 150,000 words drops them, 夏虫不可语冰 for one, and then a slip in them can't be undone: `xiachongbukeyibing` was 下冲不可以并. They have Wanxiang's reading and the frequency of the rarest other word, so that they come first only where the letters leave little else. `pinyin.dat` grows by 0.27 MB and the heap from 3.90 to 4.16 MB; `sentences.tsv` stays at 41 of 50.
- **Everyday phrases:** Wanxiang counts phrases like 就做 mostly as two words, which left them behind rarer nouns like 久坐. `make_word_list.py` lifts 370 words made of an adverb or auxiliary and an everyday verb by a factor of 1.8. That changes which word comes first for ten readings (就做, 别去, 又问, 没住, …) and none of the `sentences.tsv` results.
- **Single characters:** 17,037 readings with AOSP's own frequencies. Wanxiang counts characters and words on different scales, and the decoder needs one.
- **First strokes:** [Conway Stroke Data](https://github.com/stroke-input/stroke-input-data) by Conway (@yawnoc), CC BY 4.0. To rebuild `Resources/characters.txt` from `codepoint-character-sequence.txt` (SHA-256 `1304919cad309c7c75be5b6aa9dfa343b588665d183b1270c9bf8b273812b2f0`), run `python3 tools/make_characters.py --strokes codepoint-character-sequence.txt --out Resources/characters.txt` in this directory. The table also marks GB 2312 characters for ranking.

## Changes to the AOSP code

Each is marked `Type4Me:` where it was made. The dictionary format differs from Android's, so the two can't read each other's files.

- **Limits.** Longer input (104 letters, 20 syllables) and larger search, milestone and node pools. Android's sizes silently drop candidates with this many words.
- **Format.** Word counts and offsets are 32 bits on disk, and node counters 16 bits instead of 8.
- **No user dictionary.** A NULL path is allowed, so nothing typed is stored.
- **Fixes.** A double free and a leak in `DictTrie`; marks counted though not stored; the last word of each length unreachable; a choice left over from the previous composition; reads past the end of letters without a terminator; out-of-bounds writes in the builder's spelling table.
- **Fuzzy pinyin.** `t4m_pinyin_set_fuzzy` turns on z/zh, c/ch, s/sh, l/n, en/eng and in/ing one by one; all are off by default. A full syllable is also looked up under its similar spellings, each costing 2,400 (a word 20 times rarer). Bare initials keep their one meaning, so abbreviations don't change. A whole word spelled as typed still comes before any similar one. With every pair off the results are identical to the unmodified engine.
- **Builder.** No limit of 4 characters or frequency 60; up to 400,000 words.
- **Correcting slips.** `search` can stop at the best sentence and give its score, so that the keyboard can compare readings of the same letters.
- **Other sentences.** `t4m_pinyin_sentence` reads the runners-up the search already keeps, which the candidate list leaves out. `duojiuhao` gives 多就好, with 多久好 second. `t4m_pinyin_sentence_cost` gives the score of each, so that the keyboard can weigh them against readings with slips undone.
- **Associations.** `t4m_pinyin_associations` exposes the engine's own prediction of the next word, for Suggested Phrases. Nothing changed inside. The lookup writes over the search's nodes, so the wrapper resets the search after it. It takes at most 1.4 ms on a desktop.
- **Words in a sentence.** `t4m_pinyin_sentence_words` says how many dictionary words the best sentence is made of, so that the keyboard can tell a word from words put together.
- **Left out.** JNI, Android logging and user dictionary sync.

## Rebuild the dictionary

Needs the AOSP repository in `$AOSP`, the unpacked Wanxiang archive in `$WANXIANG`, and THUOCL in `$THUOCL`.

```bash
cd iOS/PinyinEngine && mkdir -p .build
c++ -std=c++14 -O1 -w -D___BUILD_MODEL___ builder/*.cpp aosp/share/*.cpp -lpthread -o .build/builder
python3 tools/make_word_list.py --wanxiang "$WANXIANG/dicts" \
    --aosp "$AOSP/jni/data/rawdict_utf16_65105_freq.txt" --characters "$AOSP/jni/data/valid_utf16.txt" \
    --idioms "$THUOCL/data/THUOCL_chengyu.txt" \
    --words 150000 --word-share 4 --out .build/words.tsv --raw .build/words.utf16
.build/builder .build/words.utf16 "$AOSP/jni/data/valid_utf16.txt" Resources/pinyin.dat
gzip -9nc .build/words.tsv > data/words.tsv.gz
```

`data/words.tsv.gz` already holds the lifted frequencies. The builder also accepts a list made from it: UTF-16 lines of `word frequency 0 reading`, with all its characters as the valid ones. The result differs from a full rebuild only by rounding.

To compare memory and accuracy with a larger dictionary, use `--words 300000`: `pinyin.dat` grows from 3.9 MB to 7.6 MB, and so does the memory it takes.

## Check it

`tests/engine_check.cpp` reads the heap size with glibc's `mallinfo2`, so it builds on Linux only.

```bash
g++ -std=c++14 -O2 -g -w -fsanitize=address,undefined tests/engine_check.cpp PinyinEngine.cpp aosp/share/*.cpp -lpthread -o .build/check
.build/check Resources/pinyin.dat accuracy tests/sentences.tsv
.build/check Resources/pinyin.dat fuzz 100000
```

`tests/make_variants.py` writes the same words with sounds mixed up or keys mistyped, for the `accuracy` command. The last argument turns fuzzy pairs on (`63` is all of them):

```bash
python3 tests/make_variants.py accented 63 word > .build/accented.tsv
.build/check Resources/pinyin.dat accuracy .build/accented.tsv 63
```

The app's own rules (what space, return and shift do) are tested in `UnitTests/TypingTests.swift`.
