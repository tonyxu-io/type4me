// Host-side check of the engine and dictionary. See ../README.md.
//   engine-check <dictionary> accuracy <sentences.tsv> [fuzzy pairs]
//   engine-check <dictionary> fuzz <rounds> [fuzzy pairs]
//   engine-check <dictionary> show <letters>...
#include <malloc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <algorithm>
#include <chrono>
#include <fstream>
#include <random>
#include <string>
#include <vector>

#include "../PinyinEngine.h"

static std::string candidate(int index) {
  uint16_t buffer[128];
  int length = t4m_pinyin_candidate(index, buffer, 128);
  std::string out;
  for (int i = 0; i < length; i++) {
    unsigned c = buffer[i];
    if (c < 0x80) out += char(c);
    else if (c < 0x800) { out += char(0xC0 | c >> 6); out += char(0x80 | (c & 63)); }
    else { out += char(0xE0 | c >> 12); out += char(0x80 | (c >> 6 & 63)); out += char(0x80 | (c & 63)); }
  }
  return out;
}

// As the keyboard ranks them: a word spelled as typed before a sentence that
// relies on similar sounds.
static std::string ranked(int index) {
  bool exact_second = t4m_pinyin_fuzzy_count(0) > 0 && t4m_pinyin_fuzzy_count(1) == 0 &&
      candidate(0).size() == candidate(1).size();
  return candidate(exact_second && index < 2 ? 1 - index : index);
}

// An exact copy without a terminator, so that ASan sees any read past the end.
static int search(const std::string &text) {
  std::vector<char> letters(text.begin(), text.end());
  return t4m_pinyin_search(letters.data(), int(letters.size()));
}

static void show(const char *letters) {
  int count = search(letters);
  printf("%s [%d]", letters, count);
  for (int i = 0; i < std::min(count, 12); i++) printf(" %s", ranked(i).c_str());
  uint16_t starts[64];
  int n = t4m_pinyin_syllable_starts(starts, 64);
  printf(" |");
  for (int i = 0; i < n; i++) printf(" %d", starts[i]);
  printf("\n");
  t4m_pinyin_reset();
}

static int accuracy(const char *path) {
  std::ifstream file(path);
  std::string line;
  std::vector<double> times;
  int right = 0, near = 0, total = 0;
  while (std::getline(file, line)) {
    size_t tab = line.find('\t');
    if (tab == std::string::npos) continue;
    std::string want = line.substr(0, tab), letters = line.substr(tab + 1);
    letters = letters.substr(0, letters.find('\t'));
    for (size_t n = 1; n <= letters.size(); n++) {
      auto start = std::chrono::steady_clock::now();
      search(letters.substr(0, n));
      times.push_back(std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - start).count());
    }
    std::string got = ranked(0);
    total++;
    int count = search(letters);
    for (int i = 0; i < std::min(count, 5); i++)
      if (ranked(i) == want) { near++; break; }
    if (got == want) right++;
    else if (total <= 60) printf("  %s -> %s\n", want.c_str(), got.c_str());
    t4m_pinyin_reset();
  }
  std::sort(times.begin(), times.end());
  printf("%d of %d right, %d in the first 5; per key median %.0f us, p99 %.0f us, max %.0f us\n", right, total, near,
         times[times.size() / 2], times[times.size() * 99 / 100], times.back());
  return 0;
}

static int fuzz(int rounds) {
  std::mt19937 random(1);
  const char *parts[] = {"zh", "sh", "ch", "s", "ss", "a", "e", "o", "n", "g", "'", "xi", "an", "xian", "lv", "nve",
                         "shi", "yi", "ji", "zhuang", "i", "u", "v", "b", "q", "w", "''", "m", "ng", "h", "z", "j"};
  for (int r = 0; r < rounds; r++) {
    random.seed(r);
    if (getenv("TRACE")) fprintf(stderr, "round %d\n", r);
    std::string text;
    int mode = random() % 4, steps = 1 + random() % 40;
    for (int s = 0; s < steps; s++) {
      int action = random() % 20;
      int count = 0;
      if (action < 13) {
        if (mode == 0) text += char('a' + random() % 26);
        else if (mode == 1) text += parts[random() % 6];
        else text += parts[random() % 32];
        if (text.size() > size_t(t4m_pinyin_max_letters)) text.resize(t4m_pinyin_max_letters);
        count = search(text);
      } else if (action < 15 && !text.empty()) {
        text.pop_back();
        count = text.empty() ? (t4m_pinyin_reset(), 0) : search(text);
      } else if (action < 18 && !text.empty()) {
        count = search(text);
        if (count > 0) {
          int index = random() % count;
          std::string chosen = candidate(index);
          count = t4m_pinyin_choose(index);
          int fixed = t4m_pinyin_chosen_length();
          if (fixed == 0) { printf("nothing chosen: %s #%d\n", text.c_str(), index); return 1; }
        }
      } else if (action == 18 && !text.empty()) {
        // Undo as the keyboard does it: the same steps must give the same text.
        t4m_pinyin_reset();
        count = search(text);
        if (count > 1) {
          int index = 1 + random() % (count - 1);
          t4m_pinyin_choose(index);
          std::string first = candidate(0);
          t4m_pinyin_reset();
          search(text);
          count = t4m_pinyin_choose(index);
          if (candidate(0) != first) { printf("replay differs: %s #%d\n", text.c_str(), index); return 1; }
        }
      } else {
        t4m_pinyin_reset();
        text.clear();
      }
      if (!text.empty() && t4m_pinyin_chosen_length() == 0) {
        // Another reading looked at in between must leave no trace.
        std::string other = text;
        int before = search(text);
        std::string first = candidate(0);
        other[random() % other.size()] = char('a' + random() % 26);
        t4m_pinyin_search_sentence(other.data(), int(other.size()));
        candidate(0);
        count = search(text);
        if (count != before || candidate(0) != first) { printf("changed by another reading: %s\n", text.c_str()); return 1; }
      }
      int fixed = t4m_pinyin_chosen_length();
      for (int index : {-1, count, count + 1 + int(random() % 1000)}) {
        if (t4m_pinyin_choose(index) != count || t4m_pinyin_chosen_length() != fixed || !candidate(index).empty()) {
          printf("position %d of %d accepted: %s\n", index, count, text.c_str());
          return 1;
        }
      }
      for (int i = 0; i < count; i += 1 + i / 4) {
        candidate(i);
        t4m_pinyin_fuzzy_count(i);
      }
      for (int rank = -1; rank < 7; rank++) {
        uint16_t sentence[64];
        int length = t4m_pinyin_sentence(rank, sentence, 64);
        t4m_pinyin_sentence_fuzzy_count(rank);
        if ((rank < 0 || rank > 4 || count == 0) && length != 0) { printf("sentence %d: %s\n", rank, text.c_str()); return 1; }
      }
      uint16_t starts[64];
      int n = t4m_pinyin_syllable_starts(starts, 64);
      for (int i = 1; i < n; i++)
        if (starts[i] < starts[i - 1] || starts[i] > text.size()) { printf("bad starts: %s\n", text.c_str()); return 1; }
    }
    t4m_pinyin_reset();
  }
  printf("%d rounds passed\n", rounds);
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 4) return 2;
  size_t before = mallinfo2().uordblks + mallinfo2().hblkhd;
  if (!t4m_pinyin_open(argv[1])) { printf("could not open %s\n", argv[1]); return 1; }
  search("nihao");
  t4m_pinyin_reset();
  printf("heap %.2f MB\n", double(mallinfo2().uordblks + mallinfo2().hblkhd - before) / 1048576);
  std::string command = argv[2];
  if (command != "show" && argc > 4) t4m_pinyin_set_fuzzy(uint32_t(atoi(argv[4])));
  if (const char *pairs = getenv("FUZZY")) t4m_pinyin_set_fuzzy(uint32_t(atoi(pairs)));
  int result = 0;
  if (command == "accuracy") result = accuracy(argv[3]);
  else if (command == "fuzz") result = fuzz(atoi(argv[3]));
  else for (int i = 3; i < argc; i++) show(argv[i]);
  t4m_pinyin_close();
  return result;
}
