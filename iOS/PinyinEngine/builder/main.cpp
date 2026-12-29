// Turns a word list into the binary dictionary the engine loads.
// Usage: build-dictionary <words.utf16> <valid-characters.utf16> <output.dat>
#include <stdio.h>
#include "../aosp/include/dicttrie.h"

int main(int argc, char *argv[]) {
  if (argc != 4) {
    fprintf(stderr, "usage: %s words.utf16 valid.utf16 output.dat\n", argv[0]);
    return 2;
  }
  ime_pinyin::DictTrie dictionary;
  if (!dictionary.build_dict(argv[1], argv[2])) return 1;
  return dictionary.save_dict(argv[3]) ? 0 : 1;
}
