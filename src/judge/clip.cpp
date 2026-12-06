#include "judge/clip.h"

#include <onnxruntime_cxx_api.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
#include <vector>

// Long side the model sees. All tests used 768; 1024 separated the blurry photo
// a little more on one folder but peaked ~400 MB higher.
static constexpr int kSide = 768;

struct ClipScorer::Impl {
  Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "story"};
  Ort::Session session{nullptr};
};

ClipScorer::ClipScorer(const std::filesystem::path& model_path) {
  try {
    impl_ = std::make_unique<Impl>();
    impl_->session = Ort::Session(impl_->env, model_path.c_str(), Ort::SessionOptions{});
  } catch (const Ort::Exception& e) {
    std::cerr << "Error: could not load the CLIP-IQA+ model at " << model_path << ": " << e.what()
              << "\n(make it with tools/export_clipiqa.py)\n";
    impl_.reset();
  }
}

ClipScorer::~ClipScorer() = default;

bool ClipScorer::ok() const { return impl_ != nullptr; }

// Shrinks img to a long side of kSide by averaging each block of pixels (like
// PIL's BOX filter, which the tests used; never enlarges), and lays it out the
// way the model wants: three planes R, then G, then B, as floats from 0 to 1.
static std::vector<float> model_input(const Image& img, int& w, int& h) {
  const double scale = std::min(1.0, static_cast<double>(kSide) / std::max(img.w, img.h));
  w = std::max(1, static_cast<int>(std::lround(img.w * scale)));
  h = std::max(1, static_cast<int>(std::lround(img.h * scale)));
  const size_t plane = static_cast<size_t>(w) * h;
  std::vector<float> out(3 * plane);
  for (int y = 0; y < h; ++y) {
    const int y0 = static_cast<int>(static_cast<long>(y) * img.h / h);
    const int y1 = std::max(y0 + 1, static_cast<int>(static_cast<long>(y + 1) * img.h / h));
    for (int x = 0; x < w; ++x) {
      const int x0 = static_cast<int>(static_cast<long>(x) * img.w / w);
      const int x1 = std::max(x0 + 1, static_cast<int>(static_cast<long>(x + 1) * img.w / w));
      uint32_t r = 0, g = 0, b = 0;
      for (int sy = y0; sy < y1; ++sy) {
        const uint8_t* p = &img.px[(static_cast<size_t>(sy) * img.w + x0) * 4];
        for (int sx = x0; sx < x1; ++sx, p += 4) { r += p[0]; g += p[1]; b += p[2]; }
      }
      const float n = 255.0f * (y1 - y0) * (x1 - x0);
      const size_t i = static_cast<size_t>(y) * w + x;
      out[i] = r / n;
      out[plane + i] = g / n;
      out[2 * plane + i] = b / n;
    }
  }
  return out;
}

std::optional<float> ClipScorer::score(const Image& img) {
  if (!impl_ || img.w <= 0 || img.h <= 0 || img.px.size() != static_cast<size_t>(img.w) * img.h * 4)
    return std::nullopt;

  int w = 0, h = 0;
  std::vector<float> input = model_input(img, w, h);
  const std::array<int64_t, 4> shape{1, 3, h, w};  // 1 photo, 3 colours, rows, columns
  try {
    Ort::MemoryInfo cpu = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    Ort::Value tensor =
        Ort::Value::CreateTensor<float>(cpu, input.data(), input.size(), shape.data(), shape.size());
    const char* in_names[] = {"image"};   // names given when the model was exported
    const char* out_names[] = {"score"};
    // ponytail: ONNX Runtime keeps some memory per photo shape it has seen. In the
    // review, 500 random shapes grew 440 -> 568 MB, then levelled off; real folders
    // have a handful of shapes. Fix if it bites: one fixed shape (needs the blur weights re-learned).
    auto out = impl_->session.Run(Ort::RunOptions{nullptr}, in_names, &tensor, 1, out_names, 1);
    return out[0].GetTensorData<float>()[0];
  } catch (const Ort::Exception&) {
    return std::nullopt;
  }
}
