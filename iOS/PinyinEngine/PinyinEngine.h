// Plain C interface to the AOSP PinyinIME decoder, for Swift.
//
// The decoder is one global object with no locking: call it from one thread.
#ifndef TYPE4ME_PINYIN_ENGINE_H
#define TYPE4ME_PINYIN_ENGINE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The most letters and apostrophes one composition may hold.
extern const int32_t t4m_pinyin_max_letters;

/// Loads the dictionary. Returns false, leaving nothing loaded, when the file
/// is missing or damaged.
bool t4m_pinyin_open(const char *dictionary_path);
void t4m_pinyin_close(void);

/// Sounds that may stand for each other. A word read this way ranks below
/// others unless it is about 20 times as frequent.
enum {
  T4M_FUZZY_ZH_Z = 1,
  T4M_FUZZY_CH_C = 2,
  T4M_FUZZY_SH_S = 4,
  T4M_FUZZY_N_L = 8,
  T4M_FUZZY_EN_ENG = 16,
  T4M_FUZZY_IN_ING = 32,
};

/// Sets which pairs count, none after opening. A change forgets the current
/// composition.
void t4m_pinyin_set_fuzzy(uint32_t pairs);

/// Decodes `letters` (a-z and '). Candidates already chosen stay chosen while
/// the letters they cover are unchanged. Reads `length` bytes and needs no
/// terminator. Returns the number of candidates.
int32_t t4m_pinyin_search(const char *letters, int32_t length);

/// Like `t4m_pinyin_search`, but finds only candidate 0, in less time.
int32_t t4m_pinyin_search_sentence(const char *letters, int32_t length);

/// How unlikely the sentence at `rank` is (see `t4m_pinyin_sentence`): the
/// negative log of its probability. 0 when there is none.
float t4m_pinyin_sentence_cost(int32_t rank);

/// How many dictionary words candidate 0 is put together from, without those
/// already chosen. Only right after `t4m_pinyin_search` or a choice.
int32_t t4m_pinyin_sentence_words(void);

/// Copies the whole sentence at `rank` as `t4m_pinyin_candidate` does: 0 is
/// candidate 0, then come up to 4 less likely ones. Texts can repeat.
int32_t t4m_pinyin_sentence(int32_t rank, uint16_t *buffer, int32_t capacity);

/// `t4m_pinyin_fuzzy_count` for the sentence at `rank`.
int32_t t4m_pinyin_sentence_fuzzy_count(int32_t rank);

/// One of the syllables the engine knows, in capitals, or NULL past the last.
/// Valid until the next call.
const char *t4m_pinyin_spelling(int32_t index);

/// Copies candidate `index` as UTF-16 into `buffer`, without a terminator.
/// Returns its length, or 0 when there is none or it does not fit.
/// Candidate 0 is the whole sentence, including what has been chosen.
int32_t t4m_pinyin_candidate(int32_t index, uint16_t *buffer, int32_t capacity);

/// How many syllables of candidate `index` were read as a similar sound. 0
/// means it is spelled as typed. When candidate 0 is not, the best word that
/// is, if the letters spell one, is candidate 1.
int32_t t4m_pinyin_fuzzy_count(int32_t index);

/// Chooses a candidate. Returns the number of candidates for what is left.
/// An `index` outside the current list changes nothing and returns its count.
/// To undo, reset, search again and repeat the earlier choices: the decoder's
/// own undo fails when the letters end in something it cannot read. Look each
/// one up again if the letters changed, since positions shift.
int32_t t4m_pinyin_choose(int32_t index);

/// How many Chinese characters have been chosen.
int32_t t4m_pinyin_chosen_length(void);

/// Copies where each syllable starts in the letters; the last entry is the end
/// of the decoded part. Returns how many entries were written.
int32_t t4m_pinyin_syllable_starts(uint16_t *buffer, int32_t capacity);

/// Copies up to `limit` words that often follow `text`, likeliest first, each
/// ending in a 0. Only the last 2 characters of `text` count. Forgets the
/// current composition: the engine looks these up in the search's own memory.
/// Returns how many units were written.
int32_t t4m_pinyin_associations(const uint16_t *text, int32_t length, int32_t limit, uint16_t *buffer, int32_t capacity);

/// Forgets the current composition.
void t4m_pinyin_reset(void);

#ifdef __cplusplus
}
#endif

#endif
