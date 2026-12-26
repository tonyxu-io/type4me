#ifndef T4M_RERANKER_H
#define T4M_RERANKER_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A small language model over Chinese characters: how likely is this text
/// after that one? Not thread safe; one call at a time.
typedef struct t4m_lm t4m_lm;

/// Maps the weights, a `chinese-ime-lm` safetensors file. NULL when the file
/// is missing, damaged or of another shape.
t4m_lm *t4m_lm_open(const char *path);
void t4m_lm_close(t4m_lm *model);

/// The mean log probability for each character of `text` after `before`, both
/// UTF-16. NAN when the model can't judge it: it is empty, too long, or holds
/// a character the model doesn't know. Of `before` only the end counts.
float t4m_lm_score(t4m_lm *model, const uint16_t *before, int32_t before_length, const uint16_t *text, int32_t length);

/// Works through the end of `before` ahead of the texts to come after it.
void t4m_lm_prepare(t4m_lm *model, const uint16_t *before, int32_t length);

/// Forgets the texts seen so far, which are kept to save work.
void t4m_lm_forget(t4m_lm *model);

/// How many characters were worked through since opening, repeats left out.
int64_t t4m_lm_steps(const t4m_lm *model);

#ifdef __cplusplus
}
#endif

#endif
