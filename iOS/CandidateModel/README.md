# Candidate model

A small language model that puts the keyboard's candidates in order, on the phone. A prototype. It doesn't read pinyin: the [pinyin engine](../PinyinEngine/README.md) says what the letters can mean, and the model says which of that goes on best from the text before the cursor.

| Path | Contents |
|---|---|
| `Reranker.{h,cpp}` | Reads the weights and scores a text. No dependencies |
| `Resources/reranker.safetensors` | The weights: 4.25 million, int8, 4.5 MB |
| `../Keyboard/Typing/Core/CandidateModel.swift` | Loads and frees it, and asks it off the main thread |
| `../Keyboard/Typing/Core/LocalRanker.swift` | When to change the order, when to leave the text model out, and the fallback |

## Weights

`sentence-model.safetensors` of [msime/pinyin-ime-reranker-4M](https://huggingface.co/msime/pinyin-ime-reranker-4M), renamed. 4,486,280 bytes, SHA-256 `86ac529510cb3b4968a5e6ade83ec8080f5b34a0a681e75c362accbbd387d1c1`.

`houko/pinyin-ime-reranker-4M` holds only a model card: `resolve/main/sentence-model.safetensors` there answers 404 `EntryNotFound` (checked December 2026). The file came from `msime`, the organisation of the project that trained it.

Weights: Apache-2.0. Trained on the Chinese part of [C4](https://huggingface.co/datasets/allenai/c4) (ODC-BY) and on [LCCC](https://github.com/thu-coai/CDial-GPT) (MIT). The attribution also stands in the file's own metadata, which must stay, and ships in `../PinyinEngine/Resources/THIRD_PARTY_NOTICES.txt`, section 5.

The training code in [chinese-ime-lm](https://github.com/metasequoiaime/chinese-ime-lm) is GPL-3.0. None of it is here: `Reranker.cpp` was written from the description of the format.

## Rules

- For letters as typed, the mean log likelihood per character is compared among the readings that cover all of them.
- **Joined words** (多就好, 多久好) give way to one that is better by more than 0.5.
- **A word of the dictionary** gives way only right after a Chinese character, and by more than 2.0. Without a context it always stays.
- **Letters with a slip**: the eight likeliest texts are compared, from all readings and the engine's runners-up in each. They explain the same letters but differ in length, so totals are compared, not means: the model's log likelihood, minus what the slips cost (`KeyFix`), minus 0.3 of the engine's own cost. These questions take longer than the table under Cost; see there.
- A sentence that seems to go on, or a slip that also reads as shorthand, is asked about in the same way.
- **One or two initials** (h, hj) give way right after a Chinese character, by more than 0.5: 保护 + hj is 环境, 我想 + hj is 回家. Without a word before them the usual one stays, for two initials the one in `EverydayInitials`. The text model is never asked about them.
- Left alone: the user's own picks and corrections, longer shorthand, and what the text model has decided. Blocked words are never compared.
- It is asked right after each key, without a pause. An answer later than 100 ms is dropped. If a finger has come down since, the change waits until it is gone.
- With Smart Ranking on, the text model is asked only about five syllables or more, mixed input (shorthand, slips, English), and joined words whose best reading scores below -5.0, which is how names look.
- **Without the model** (missing or damaged file), `HabitScorer` counts which characters followed each other in the user's picks and phrases. With slips it adds to the engine's cost, which then counts in full. Otherwise it needs a lead of 1.5. It never touches a dictionary word, and leaves names and joined words to the text model.

## How the numbers were chosen

With this engine's own candidates for the inputs of `eval/sentences-ctx-v1` in chinese-ime-lm (revision `b51c401`), at each margin: first candidates put right / made wrong.

| Margin | Joined words (996) | Five syllables or more (1,491) | Dictionary words in sentences (1,560) | Dictionary words, no context (1,737) |
|---|---|---|---|---|
| 0 | 122 / 50 | 228 / 81 | 102 / 65 | 58 / 360 |
| 0.5 | **90 / 12** | **76 / 7** | 79 / 33 | 42 / 223 |
| 1.0 | 56 / 2 | 25 / 2 | 50 / 20 | 22 / 149 |
| 2.0 | 13 / 0 | 0 / 0 | **25 / 1** | 5 / 44 |

Joined words come first correctly in 654 of 996 cases without the model and 732 with it. The last column is a sample of `quanpin-words-v1.tsv`, and is why words need a context: right after a Chinese character 2.0 gives 23 / 1. The margins were read off the same cases, so expect a little less elsewhere; each half of them gives the same picture. The cases are news and chat, not anyone's typing.

### One or two initials

The words of one or two characters in the chat sentences of the same set (everything but `gov`), by their initials only, against the first ten candidates. How many come first:

| | Cases | Engine | With `EverydayInitials` | And the model at 0.5 |
|---|---|---|---|---|
| Two initials after a Chinese character | 2,805 | 1,022 | 1,155 | **1,791** |
| Two initials, no word before | 742 | 335 | **366** | 414 |
| One initial after a Chinese character | 3,626 | 2,011 | – | **2,442** |
| One initial, no word before | 704 | **298** | – | 225 |

Bold is what the keyboard does. Without a word before them, two initials would gain a little more, but the first candidate would then change after it was shown. "No word before" means after a mark or at the start of the text. `EverydayInitials` was written by hand, not from these cases, and favours what people write to each other: on the official documents of the set (`gov`) it does worse than the engine alone, 253 against 446 of 1,530 after a Chinese character, and the model then puts 1,080 right.

Below -5.0 the first joined reading is right in about half of the cases, above it in nearly nine of ten. All nine names of people and places tried score below it (欧阳娜娜 -5.1, 陈思远 -6.6), all six everyday phrases above (晚上见 -4.1).

## Cost

`LocalRankingTests` types eight sentences and prints this. On a desktop (Ryzen 5825U, Linux, SSE2), four runs:

| | Measured | Limit in the test |
|---|---|---|
| Key to answer, p50 | 4.0–5.1 ms | |
| Key to answer, p95 | 17–24 ms | 50 ms |
| Longest | 27 ms | |
| Resident memory added | 6–12 MB | 20 MB |

About 4.5 MB of that is the file, mapped and never written to, so the system can drop it at any time. Up to 2.6 MB are texts already worked out, kept so that the next letter costs less. The figure also includes what typing itself takes in the test. On a memory warning the model is closed and opens again with the next letter.

With slips it takes longer. Over 12,192 keys of made-up slips on a shared Linux machine, from the key to the answer: median 7.8 ms, p95 31 ms, longest 133 ms. 11 were over 100 ms, where the engine's order stays.

**Not measured on an iPhone.** Its publisher gives 0.33 ms per character on an M4 Pro. Run the test on a phone before relying on this.
