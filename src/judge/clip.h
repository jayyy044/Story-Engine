#pragma once
// CLIP-IQA+ photo quality score, run locally with ONNX Runtime. Best single
// signal for blur in our tests (docs/research/notes/local-photo-judging/test-results.md).
// The model file comes from tools/export_clipiqa.py.

#include "decode/decode.h"

#include <filesystem>
#include <memory>
#include <optional>

class ClipScorer {
 public:
  // Loads the model (~240 MB in memory). Check ok() after: false if the file is
  // missing or isn't the model (says why on stderr). Load once, score many.
  explicit ClipScorer(const std::filesystem::path& model_path);
  ~ClipScorer();

  bool ok() const;

  // Quality from 0 (bad, often blurry) to 1 (good). Shrinks the photo to a long
  // side of 768 first, the size it was tested at. nullopt if not ok() or it fails.
  std::optional<float> score(const Image& img);

 private:
  struct Impl;                  // ONNX Runtime types stay inside clip.cpp
  std::unique_ptr<Impl> impl_;
};
