#include "PinyinEngine.h"

#include "aosp/include/pinyinime.h"

using namespace ime_pinyin;

namespace {

bool is_open = false;

// The decoder doesn't check positions against its list, so this does.
int32_t candidate_count = 0;

int32_t text_length(const char16 *text) {
  int32_t length = 0;
  while (text[length] != 0) length++;
  return length;
}

}  // namespace

extern "C" {

const int32_t t4m_pinyin_max_letters = static_cast<int32_t>(kMaxSearchSteps) - 1;

bool t4m_pinyin_open(const char *dictionary_path) {
  t4m_pinyin_close();
  is_open = dictionary_path != nullptr && im_open_decoder(dictionary_path, nullptr);
  if (!is_open) {
    im_close_decoder();
    return false;
  }
  // "zh", "ch" and "sh" on their own stand for a syllable, like any initial.
  im_enable_shm_as_szm(true);
  im_enable_ym_as_szm(true);
  return true;
}

void t4m_pinyin_close(void) {
  if (is_open) im_close_decoder();
  is_open = false;
  candidate_count = 0;
}

void t4m_pinyin_set_fuzzy(uint32_t pairs) {
  if (!is_open) return;
  im_set_fuzzy_pairs(pairs);
  t4m_pinyin_reset();
}

int32_t t4m_pinyin_search(const char *letters, int32_t length) {
  if (!is_open || letters == nullptr || length <= 0) return 0;
  if (length > t4m_pinyin_max_letters) length = t4m_pinyin_max_letters;
  candidate_count = static_cast<int32_t>(im_search(letters, static_cast<size_t>(length)));
  return candidate_count;
}

int32_t t4m_pinyin_search_sentence(const char *letters, int32_t length) {
  if (!is_open || letters == nullptr || length <= 0) return 0;
  if (length > t4m_pinyin_max_letters) length = t4m_pinyin_max_letters;
  candidate_count = static_cast<int32_t>(im_search_sentence(letters, static_cast<size_t>(length)));
  return candidate_count;
}

// Scores are -800 times the log, NGram's kLogValueAmplifier.
float t4m_pinyin_sentence_cost(int32_t rank) { return is_open && rank >= 0 ? im_get_sentence_score(static_cast<size_t>(rank)) / 800 : 0; }

int32_t t4m_pinyin_sentence_words(void) {
  return is_open && candidate_count > 0 ? static_cast<int32_t>(im_get_sentence_word_num()) : 0;
}

const char *t4m_pinyin_spelling(int32_t index) {
  return is_open && index >= 0 ? im_get_spelling(static_cast<size_t>(index)) : nullptr;
}

int32_t t4m_pinyin_candidate(int32_t index, uint16_t *buffer, int32_t capacity) {
  if (!is_open || index < 0 || index >= candidate_count || buffer == nullptr || capacity <= 1) return 0;
  if (im_get_candidate(static_cast<size_t>(index), buffer, static_cast<size_t>(capacity)) == nullptr) return 0;
  return text_length(buffer);
}

int32_t t4m_pinyin_sentence(int32_t rank, uint16_t *buffer, int32_t capacity) {
  if (!is_open || rank < 0 || candidate_count <= 0 || buffer == nullptr || capacity <= 1) return 0;
  if (im_get_sentence(static_cast<size_t>(rank), buffer, static_cast<size_t>(capacity)) == nullptr) return 0;
  return text_length(buffer);
}

int32_t t4m_pinyin_sentence_fuzzy_count(int32_t rank) {
  if (!is_open || rank < 0 || candidate_count <= 0) return 0;
  return static_cast<int32_t>(im_get_sentence_fuzzy_num(static_cast<size_t>(rank)));
}

int32_t t4m_pinyin_fuzzy_count(int32_t index) {
  if (!is_open || index < 0 || index >= candidate_count) return 0;
  return static_cast<int32_t>(im_get_fuzzy_num(static_cast<size_t>(index)));
}

int32_t t4m_pinyin_choose(int32_t index) {
  if (!is_open || index < 0 || index >= candidate_count) return candidate_count;
  candidate_count = static_cast<int32_t>(im_choose(static_cast<size_t>(index)));
  return candidate_count;
}

int32_t t4m_pinyin_chosen_length(void) {
  return is_open ? static_cast<int32_t>(im_get_fixed_len()) : 0;
}

int32_t t4m_pinyin_syllable_starts(uint16_t *buffer, int32_t capacity) {
  if (!is_open || buffer == nullptr) return 0;
  const uint16 *starts = nullptr;
  int32_t count = static_cast<int32_t>(im_get_spl_start_pos(starts));
  if (starts == nullptr || count <= 0) return 0;
  count += 1;
  if (count > capacity) count = capacity;
  for (int32_t i = 0; i < count; i++) buffer[i] = starts[i];
  return count;
}

int32_t t4m_pinyin_associations(const uint16_t *text, int32_t length, int32_t limit, uint16_t *buffer, int32_t capacity) {
  if (!is_open || text == nullptr || length <= 0 || buffer == nullptr) return 0;
  const int32_t kept = length < 2 ? length : 2;
  char16 history[3] = {0, 0, 0};
  for (int32_t i = 0; i < kept; i++) history[i] = text[length - kept + i];
  char16 (*words)[kMaxPredictSize + 1] = nullptr;
  const int32_t found = static_cast<int32_t>(im_get_predicts(history, words));
  int32_t used = 0;
  for (int32_t i = 0; i < found && i < limit; i++) {
    const int32_t size = text_length(words[i]) + 1;
    if (used + size > capacity) break;
    for (int32_t j = 0; j < size; j++) buffer[used + j] = words[i][j];
    used += size;
  }
  // The lookup overwrote the nodes a next search would continue from.
  t4m_pinyin_reset();
  return used;
}

void t4m_pinyin_reset(void) {
  if (is_open) im_reset_search();
  candidate_count = 0;
}

}  // extern "C"
