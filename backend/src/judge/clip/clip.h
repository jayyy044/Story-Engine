#pragma once
// CLIP model: one blur score and 1024 numbers per photo. Load once, use for every photo.

#include <filesystem>
#include <onnxruntime_cxx_api.h>
#include "decode/decode.h"
#include <optional>
#include <vector>

struct ClipOut {
  float score;               // blur score 0-1, lower = blurrier
  std::vector<float> embed;  // the 1024 numbers
};
constexpr int kSide = 768;
constexpr const char* kScorer = "clipiqa+-rn50/768";

class Clip {

private:
    //this is how ONNX run time is started 
    Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "story"};
    //session is the model loaded into memory read to be used 
    Ort::Session session{nullptr};

public:
 // Loads the model file. If it's missing or broken, prints why and ok() is false.
  explicit Clip(const std::filesystem::path& model_path);

  // True if the model loaded.
  bool ok() const;

  std::optional<ClipOut> run(const Image& img);


};

std::vector<float> to_model_input(const Image& img, int side, int& w, int& h);
