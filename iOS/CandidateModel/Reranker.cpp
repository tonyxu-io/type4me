#include "Reranker.h"

#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cmath>
#include <cstring>
#include <limits>
#include <map>
#include <memory>
#include <string>
#include <vector>

// A GPT of pre-norm blocks with tied embeddings. The matrices stay int8 in the
// mapped file, which the system can drop and read again; only the vectors and
// the scales are copied.

namespace {

constexpr int kVocab = 8192;
constexpr int kLayers = 6;
constexpr int kHeads = 4;
constexpr int kWidth = 192;
constexpr int kHeadWidth = kWidth / kHeads;
constexpr int kInner = 4 * kWidth;
constexpr int kContext = 64;
/// More text before the cursor costs time and changes little.
constexpr int kMaxBefore = 32;
/// About 2.6 MB. One text needs at most `kContext` of them.
constexpr int kMaxNodes = 256;
constexpr uint16_t kUnknown = 1;
constexpr int kStart = 2;

// MARK: - Reading the file

/// Just enough JSON for the header of a safetensors file.
class Json {
 public:
  Json(const char *begin, const char *end) : at_(begin), end_(end) {}

  bool failed() const { return failed_; }

  bool take(char c) {
    space();
    if (at_ == end_ || *at_ != c) return false;
    at_++;
    return true;
  }

  void expect(char c) {
    if (!take(c)) failed_ = true;
  }

  std::string string() {
    std::string text;
    expect('"');
    while (!failed_) {
      if (at_ == end_) return fail();
      const char c = *at_++;
      if (c == '"') return text;
      if (c != '\\') {
        text += c;
        continue;
      }
      if (at_ == end_) return fail();
      const char escaped = *at_++;
      switch (escaped) {
        case 'n': text += '\n'; break;
        case 't': text += '\t'; break;
        case 'r': text += '\r'; break;
        case 'b': text += '\b'; break;
        case 'f': text += '\f'; break;
        case 'u': unicode(&text); break;
        default: text += escaped;
      }
    }
    return text;
  }

  int64_t integer() {
    space();
    int64_t value = 0;
    int digits = 0;
    while (at_ < end_ && *at_ >= '0' && *at_ <= '9' && digits < 15) {
      value = value * 10 + (*at_++ - '0');
      digits++;
    }
    if (digits == 0) failed_ = true;
    return value;
  }

  std::vector<int64_t> integers() {
    std::vector<int64_t> all;
    expect('[');
    if (take(']')) return all;
    do all.push_back(integer());
    while (!failed_ && take(','));
    expect(']');
    return all;
  }

 private:
  void space() {
    while (at_ < end_ && (*at_ == ' ' || *at_ == '\n' || *at_ == '\t' || *at_ == '\r')) at_++;
  }

  std::string fail() {
    failed_ = true;
    return std::string();
  }

  /// Characters outside the first plane aren't in the vocabulary.
  void unicode(std::string *text) {
    if (end_ - at_ < 4) {
      failed_ = true;
      return;
    }
    int code = 0;
    for (int i = 0; i < 4; i++) {
      const char c = *at_++;
      const int digit = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
      if (digit < 0) failed_ = true;
      code = code * 16 + digit;
    }
    if (code < 0x80) {
      *text += static_cast<char>(code);
    } else if (code < 0x800) {
      *text += static_cast<char>(0xC0 | code >> 6);
      *text += static_cast<char>(0x80 | (code & 0x3F));
    } else {
      *text += static_cast<char>(0xE0 | code >> 12);
      *text += static_cast<char>(0x80 | (code >> 6 & 0x3F));
      *text += static_cast<char>(0x80 | (code & 0x3F));
    }
  }

  const char *at_;
  const char *end_;
  bool failed_ = false;
};

/// The one character `text` consists of, or 0.
uint16_t only_character(const std::string &text) {
  const auto byte = [&](size_t i) { return static_cast<uint8_t>(text[i]); };
  if (text.size() == 1 && byte(0) < 0x80) return byte(0);
  if (text.size() == 2 && byte(0) >> 5 == 6) return static_cast<uint16_t>((byte(0) & 0x1F) << 6 | (byte(1) & 0x3F));
  if (text.size() == 3 && byte(0) >> 4 == 14) {
    return static_cast<uint16_t>((byte(0) & 0x0F) << 12 | (byte(1) & 0x3F) << 6 | (byte(2) & 0x3F));
  }
  return 0;
}

struct Tensor {
  std::string type;
  std::vector<int64_t> shape;
  std::vector<int64_t> range;
};

struct File {
  const uint8_t *bytes = nullptr;
  size_t size = 0;

  ~File() {
    if (bytes != nullptr) munmap(const_cast<uint8_t *>(bytes), size);
  }

  bool map(const char *path) {
    const int descriptor = open(path, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) return false;
    struct stat info;
    if (fstat(descriptor, &info) == 0 && info.st_size > 8) {
      void *memory = mmap(nullptr, static_cast<size_t>(info.st_size), PROT_READ, MAP_PRIVATE, descriptor, 0);
      if (memory != MAP_FAILED) {
        bytes = static_cast<const uint8_t *>(memory);
        size = static_cast<size_t>(info.st_size);
      }
    }
    close(descriptor);
    return bytes != nullptr;
  }
};

// MARK: - Arithmetic

typedef float Floats __attribute__((ext_vector_type(4)));
typedef int32_t Words __attribute__((ext_vector_type(4)));
typedef int16_t Halves __attribute__((ext_vector_type(8)));
typedef int8_t Bytes __attribute__((ext_vector_type(8)));

template <typename Vector, typename Element>
inline Vector load(const Element *from) {
  Vector vector;
  std::memcpy(&vector, from, sizeof vector);
  return vector;
}

inline float sum(Floats a, Floats b, Floats c, Floats d) {
  const Floats all = (a + b) + (c + d);
  return (all[0] + all[1]) + (all[2] + all[3]);
}

/// `count` is a multiple of 16 for every row here. In steps, since compilers
/// widen bytes to floats one by one otherwise.
inline float dot(const int8_t *a, const float *b, int count) {
  Floats sums[4] = {0, 0, 0, 0};
  for (int i = 0; i < count; i += 16) {
    for (int half = 0; half < 2; half++) {
      const Halves wide = __builtin_convertvector(load<Bytes>(a + i + 8 * half), Halves);
      const Words low = __builtin_convertvector(wide.lo, Words);
      const Words high = __builtin_convertvector(wide.hi, Words);
      sums[2 * half] += __builtin_convertvector(low, Floats) * load<Floats>(b + i + 8 * half);
      sums[2 * half + 1] += __builtin_convertvector(high, Floats) * load<Floats>(b + i + 8 * half + 4);
    }
  }
  return sum(sums[0], sums[1], sums[2], sums[3]);
}

inline float dot(const float *a, const float *b, int count) {
  Floats sums[4] = {0, 0, 0, 0};
  for (int i = 0; i < count; i += 16) {
    for (int part = 0; part < 4; part++) sums[part] += load<Floats>(a + i + 4 * part) * load<Floats>(b + i + 4 * part);
  }
  return sum(sums[0], sums[1], sums[2], sums[3]);
}

struct Matrix {
  int rows = 0;
  int columns = 0;
  const int8_t *weights = nullptr;
  std::vector<float> scale;
  std::vector<float> bias;

  void apply(const float *in, float *out) const {
    for (int row = 0; row < rows; row++) {
      out[row] = dot(weights + static_cast<size_t>(row) * columns, in, columns) * scale[row] + bias[row];
    }
  }
};

struct Norm {
  std::vector<float> weight;
  std::vector<float> bias;

  void apply(const float *in, float *out) const {
    float mean = 0;
    for (int i = 0; i < kWidth; i++) mean += in[i];
    mean /= kWidth;
    float variance = 0;
    for (int i = 0; i < kWidth; i++) variance += (in[i] - mean) * (in[i] - mean);
    const float factor = 1 / std::sqrt(variance / kWidth + 1e-5f);
    for (int i = 0; i < kWidth; i++) out[i] = (in[i] - mean) * factor * weight[i] + bias[i];
  }
};

struct Block {
  Norm before_attention, before_inner;
  Matrix qkv, proj, fc, out;
};

/// One character after all those before it.
struct Node {
  int parent = -1;
  int child = -1;
  int sibling = -1;
  int depth = 0;
  uint16_t token = 0;
  bool has_total = false;
  /// The log of what the likelihoods of all characters to follow add up to.
  float total = 0;
  float state[kWidth];
  float keys[kLayers][kWidth];
  float values[kLayers][kWidth];
};

}  // namespace

struct t4m_lm {
  File file;
  std::vector<uint16_t> tokens = std::vector<uint16_t>(0x10000, kUnknown);
  const int8_t *embedding = nullptr;
  std::vector<float> embedding_scale;
  std::vector<float> positions;
  Block blocks[kLayers];
  Norm last;
  std::vector<Node> nodes;
  int64_t steps = 0;

  bool open(const char *path);
  /// Returns the node of the last character of `before`.
  int prepare(const uint16_t *before, int length, int room);
  float score(const uint16_t *before, int before_length, const uint16_t *text, int length);

 private:
  std::map<std::string, Tensor> tensors_;
  const uint8_t *data_ = nullptr;
  size_t data_size_ = 0;

  bool read_header();
  bool read_vocabulary(const std::string &json);
  const uint8_t *find(const std::string &name, const char *type, size_t width, const std::vector<int64_t> &shape);
  bool read(const std::string &name, const std::vector<int64_t> &shape, std::vector<float> *into);
  bool read(const std::string &name, Norm *norm);
  bool read(const std::string &name, int rows, int columns, Matrix *matrix);

  int next(int parent, uint16_t token);
  void compute(Node *node);
  float likelihood(Node *node, uint16_t token);
};

bool t4m_lm::open(const char *path) {
  if (path == nullptr || !file.map(path) || !read_header()) return false;
  const uint8_t *weights = find("tok.weight", "I8", 1, {kVocab, kWidth});
  if (weights == nullptr) return false;
  embedding = reinterpret_cast<const int8_t *>(weights);
  if (!read("tok.weight.scale", {kVocab}, &embedding_scale) || !read("pos.weight", {kContext, kWidth}, &positions) || !read("ln_f", &last)) return false;
  for (int i = 0; i < kLayers; i++) {
    const std::string name = "blocks." + std::to_string(i) + ".";
    Block &block = blocks[i];
    if (!read(name + "ln1", &block.before_attention) || !read(name + "ln2", &block.before_inner)) return false;
    if (!read(name + "qkv", 3 * kWidth, kWidth, &block.qkv) || !read(name + "proj", kWidth, kWidth, &block.proj)) return false;
    if (!read(name + "fc", kInner, kWidth, &block.fc) || !read(name + "out", kWidth, kInner, &block.out)) return false;
  }
  tensors_.clear();
  return true;
}

bool t4m_lm::read_header() {
  uint64_t length = 0;
  for (int i = 0; i < 8; i++) length |= static_cast<uint64_t>(file.bytes[i]) << (8 * i);
  if (length > file.size - 8) return false;
  data_ = file.bytes + 8 + length;
  data_size_ = file.size - 8 - static_cast<size_t>(length);

  std::map<std::string, std::string> about;
  Json json(reinterpret_cast<const char *>(file.bytes) + 8, reinterpret_cast<const char *>(data_));
  json.expect('{');
  do {
    const std::string name = json.string();
    json.expect(':');
    json.expect('{');
    Tensor tensor;
    do {
      const std::string key = json.string();
      json.expect(':');
      if (name == "__metadata__") {
        about[key] = json.string();
      } else if (key == "dtype") {
        tensor.type = json.string();
      } else if (key == "shape") {
        tensor.shape = json.integers();
      } else if (key == "data_offsets") {
        tensor.range = json.integers();
      } else {
        return false;
      }
    } while (!json.failed() && json.take(','));
    json.expect('}');
    tensors_[name] = tensor;
  } while (!json.failed() && json.take(','));
  json.expect('}');
  return !json.failed() && about["format"] == "chinese-ime-lm" && about["version"] == "1" && about["precision"] == "int8" &&
         about["tied_embeddings"] == "true" && about["config"].find("\"n_head\":" + std::to_string(kHeads) + ",") != std::string::npos &&
         read_vocabulary(about["vocab"]);
}

bool t4m_lm::read_vocabulary(const std::string &text) {
  Json json(text.data(), text.data() + text.size());
  int count = 0;
  json.expect('[');
  do {
    const uint16_t character = only_character(json.string());
    if (character != 0 && count < kVocab) tokens[character] = static_cast<uint16_t>(count);
    count++;
  } while (!json.failed() && json.take(','));
  json.expect(']');
  return !json.failed() && count == kVocab;
}

const uint8_t *t4m_lm::find(const std::string &name, const char *type, size_t width, const std::vector<int64_t> &shape) {
  const auto found = tensors_.find(name);
  if (found == tensors_.end()) return nullptr;
  const Tensor &tensor = found->second;
  size_t size = width;
  for (const int64_t side : shape) size *= static_cast<size_t>(side);
  if (tensor.type != type || tensor.shape != shape || tensor.range.size() != 2) return nullptr;
  const size_t begin = static_cast<size_t>(tensor.range[0]);
  if (begin > data_size_ || size > data_size_ - begin || static_cast<size_t>(tensor.range[1]) != begin + size) return nullptr;
  return data_ + begin;
}

bool t4m_lm::read(const std::string &name, const std::vector<int64_t> &shape, std::vector<float> *into) {
  const uint8_t *from = find(name, "F32", sizeof(float), shape);
  if (from == nullptr) return false;
  size_t count = 1;
  for (const int64_t side : shape) count *= static_cast<size_t>(side);
  into->resize(count);
  std::memcpy(into->data(), from, count * sizeof(float));
  return true;
}

bool t4m_lm::read(const std::string &name, Norm *norm) {
  return read(name + ".weight", {kWidth}, &norm->weight) && read(name + ".bias", {kWidth}, &norm->bias);
}

bool t4m_lm::read(const std::string &name, int rows, int columns, Matrix *matrix) {
  matrix->rows = rows;
  matrix->columns = columns;
  matrix->weights = reinterpret_cast<const int8_t *>(find(name + ".weight", "I8", 1, {rows, columns}));
  return matrix->weights != nullptr && read(name + ".weight.scale", {rows}, &matrix->scale) && read(name + ".bias", {rows}, &matrix->bias);
}

/// The node for `token` after `parent`, worked out only once.
int t4m_lm::next(int parent, uint16_t token) {
  if (parent < 0) {
    if (!nodes.empty()) return 0;
  } else {
    for (int child = nodes[parent].child; child >= 0; child = nodes[child].sibling) {
      if (nodes[child].token == token) return child;
    }
  }
  const int index = static_cast<int>(nodes.size());
  nodes.emplace_back();
  Node &node = nodes.back();
  node.parent = parent;
  node.token = token;
  if (parent >= 0) {
    node.depth = nodes[parent].depth + 1;
    node.sibling = nodes[parent].child;
    nodes[parent].child = index;
  }
  compute(&node);
  return index;
}

void t4m_lm::compute(Node *node) {
  steps++;
  const Node *path[kContext];
  const int count = node->depth + 1;
  const Node *step = node;
  for (int i = count - 1; i >= 0; i--) {
    path[i] = step;
    if (step->parent >= 0) step = &nodes[step->parent];
  }

  float x[kWidth], normed[kWidth], qkv[3 * kWidth], change[kWidth], inner[kInner];
  const int8_t *row = embedding + static_cast<size_t>(node->token) * kWidth;
  for (int i = 0; i < kWidth; i++) {
    x[i] = row[i] * embedding_scale[node->token] + positions[static_cast<size_t>(node->depth) * kWidth + i];
  }
  const float scale = 1 / std::sqrt(static_cast<float>(kHeadWidth));
  for (int layer = 0; layer < kLayers; layer++) {
    const Block &block = blocks[layer];
    block.before_attention.apply(x, normed);
    block.qkv.apply(normed, qkv);
    std::memcpy(node->keys[layer], qkv + kWidth, sizeof node->keys[layer]);
    std::memcpy(node->values[layer], qkv + 2 * kWidth, sizeof node->values[layer]);
    float mixed[kWidth] = {};
    for (int head = 0; head < kHeads; head++) {
      const int offset = head * kHeadWidth;
      float weight[kContext];
      float most = -std::numeric_limits<float>::infinity();
      for (int i = 0; i < count; i++) {
        weight[i] = dot(qkv + offset, path[i]->keys[layer] + offset, kHeadWidth) * scale;
        most = std::fmax(most, weight[i]);
      }
      float all = 0;
      for (int i = 0; i < count; i++) {
        weight[i] = std::exp(weight[i] - most);
        all += weight[i];
      }
      for (int i = 0; i < count; i++) {
        const float share = weight[i] / all;
        const float *value = path[i]->values[layer] + offset;
        for (int j = 0; j < kHeadWidth; j++) mixed[offset + j] += share * value[j];
      }
    }
    block.proj.apply(mixed, change);
    for (int i = 0; i < kWidth; i++) x[i] += change[i];
    block.before_inner.apply(x, normed);
    block.fc.apply(normed, inner);
    for (int i = 0; i < kInner; i++) inner[i] = 0.5f * inner[i] * (1 + std::erf(inner[i] * 0.70710678f));
    block.out.apply(inner, change);
    for (int i = 0; i < kWidth; i++) x[i] += change[i];
  }
  last.apply(x, node->state);
}

float t4m_lm::likelihood(Node *node, uint16_t token) {
  const auto value = [&](int i) { return dot(embedding + static_cast<size_t>(i) * kWidth, node->state, kWidth) * embedding_scale[i]; };
  if (!node->has_total) {
    std::vector<float> all(kVocab);
    float most = -std::numeric_limits<float>::infinity();
    for (int i = 0; i < kVocab; i++) {
      all[i] = value(i);
      most = std::fmax(most, all[i]);
    }
    double total = 0;
    for (const float one : all) total += std::exp(one - most);
    node->total = most + static_cast<float>(std::log(total));
    node->has_total = true;
  }
  return value(token) - node->total;
}

int t4m_lm::prepare(const uint16_t *before, int length, int room) {
  int kept = before == nullptr || length < 0 ? 0 : length;
  if (kept > kMaxBefore) kept = kMaxBefore;
  if (kept > room) kept = room;
  if (nodes.size() + static_cast<size_t>(kContext) > static_cast<size_t>(kMaxNodes)) nodes.clear();
  // References into it stay valid while one text is worked through.
  nodes.reserve(kMaxNodes);
  int at = next(-1, kStart);
  for (int i = length - kept; kept > 0 && i < length; i++) at = next(at, tokens[before[i]]);
  return at;
}

float t4m_lm::score(const uint16_t *before, int before_length, const uint16_t *text, int length) {
  const float unjudged = std::numeric_limits<float>::quiet_NaN();
  if (text == nullptr || length <= 0 || length > kContext) return unjudged;
  for (int i = 0; i < length; i++) {
    if (tokens[text[i]] == kUnknown) return unjudged;
  }
  // The start and all but the last character of `text` need a place too.
  int at = prepare(before, before_length, kContext - length);
  float sum = 0;
  for (int i = 0; i < length; i++) {
    const uint16_t token = tokens[text[i]];
    sum += likelihood(&nodes[at], token);
    if (i + 1 < length) at = next(at, token);
  }
  return sum / static_cast<float>(length);
}

extern "C" {

t4m_lm *t4m_lm_open(const char *path) {
  std::unique_ptr<t4m_lm> model(new t4m_lm);
  return model->open(path) ? model.release() : nullptr;
}

void t4m_lm_close(t4m_lm *model) { delete model; }

float t4m_lm_score(t4m_lm *model, const uint16_t *before, int32_t before_length, const uint16_t *text, int32_t length) {
  return model == nullptr ? std::numeric_limits<float>::quiet_NaN() : model->score(before, before_length, text, length);
}

void t4m_lm_prepare(t4m_lm *model, const uint16_t *before, int32_t length) {
  if (model != nullptr) model->prepare(before, length, kMaxBefore);
}

void t4m_lm_forget(t4m_lm *model) {
  if (model != nullptr) std::vector<Node>().swap(model->nodes);
}

int64_t t4m_lm_steps(const t4m_lm *model) { return model == nullptr ? 0 : model->steps; }

}  // extern "C"
