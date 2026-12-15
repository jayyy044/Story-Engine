// Clip: loads the CLIP model once, or reports why it couldn't.
// The real-model check needs models/clipiqa_img.onnx (tools/get_model.sh), otherwise skipped.
#include "check.h"
#include "judge/clip/clip.h"

#include <cstdio>
#include <filesystem>
#include <string>

int main() {
  // to_model_input (no model needed). 10 x 10 pure red: all R plane 1, G and B planes 0.
  {
    Image red; red.w = red.h = 10; red.px.assign(10 * 10 * 4, 0);
    for (size_t i = 0; i < red.px.size(); i += 4) red.px[i] = 255;
    int w, h; auto f = to_model_input(red, 768, w, h);
    CHECK_EQ(w, 10); CHECK_EQ(h, 10); CHECK_EQ(f.size(), size_t(300));
    for (int i = 0; i < 100; ++i) CHECK_EQ(f[i], 1.0f);
    for (int i = 100; i < 300; ++i) CHECK_EQ(f[i], 0.0f);
  }
  // 4 x 2 with side 2 -> 2 x 1. Byte i holds i*7. Each output = average of a 2 x 2 block, worked by hand:
  // left block R bytes 0,4,16,20 -> 0,28,112,140 -> 70; G -> 77; B -> 84. Right block: 126, 133, 140.
  {
    Image s; s.w = 4; s.h = 2; s.px.resize(4 * 2 * 4);
    for (size_t i = 0; i < s.px.size(); ++i) s.px[i] = uint8_t(i * 7);
    int w, h; auto f = to_model_input(s, 2, w, h);
    CHECK_EQ(w, 2); CHECK_EQ(h, 1); CHECK_EQ(f.size(), size_t(6));
    const double want[] = {70, 126, 77, 133, 84, 140};  // R R G G B B
    for (int i = 0; i < 6; ++i) CHECK_NEAR(f[i], want[i] / 255.0, 1e-6);
  }
  // 300 x 200 is under 768: same size, each value is its byte / 255 in the right plane.
  {
    Image s; s.w = 300; s.h = 200; s.px.resize(300 * 200 * 4);
    for (size_t i = 0; i < s.px.size(); ++i) s.px[i] = uint8_t(i % 251);
    int w, h; auto f = to_model_input(s, 768, w, h);
    CHECK_EQ(w, 300); CHECK_EQ(h, 200); CHECK_EQ(f.size(), size_t(3) * 300 * 200);
    for (int c = 0; c < 3; ++c)
      for (int y : {0, 117, 199})
        for (int x : {0, 42, 299})
          CHECK_NEAR(f[size_t(c) * 300 * 200 + y * 300 + x], s.px[(size_t(y) * 300 + x) * 4 + c] / 255.0, 1e-6);
  }

  // A missing file and a file that isn't a model: not ok, no crash.
  CHECK(!Clip("/no/such/model.onnx").ok());
  CHECK(!Clip(__FILE__).ok());

  if (!std::filesystem::exists(STORY_CLIP_MODEL)) {
    std::printf("SKIP: no model at %s (run tools/get_model.sh)\n", STORY_CLIP_MODEL);
    return 77;
  }
  Clip clip(STORY_CLIP_MODEL);
  CHECK(clip.ok());

  // run: an empty image gives no result.
  CHECK(!clip.run(Image{}));

  // run: a 900 x 600 checkerboard gives a score 0-1 and 1024 unit-length numbers, the same both times.
  {
    Image board; board.w = 900; board.h = 600; board.px.resize(size_t(900) * 600 * 4);
    for (int y = 0; y < 600; ++y)
      for (int x = 0; x < 900; ++x)
        for (int c = 0; c < 3; ++c)
          board.px[(size_t(y) * 900 + x) * 4 + c] = ((x / 30 + y / 30) % 2) ? 255 : 0;
    auto a = clip.run(board), b = clip.run(board);
    CHECK(a && b);
    CHECK(a->score >= 0 && a->score <= 1);
    CHECK_EQ(a->embed.size(), size_t(1024));
    double sum = 0;
    for (float v : a->embed) sum += double(v) * v;
    CHECK_NEAR(sum, 1.0, 1e-4);
    CHECK(a->embed == b->embed);
  }

  // Real photos: the one truly blurry photo scores lowest (0.436 in the Python size test at 768).
  const char* dir = SKIP_UNLESS_ENV("STORY_TWIN_PEAKS_DIR");
  int scored = 0;
  float low = 2;
  std::string low_name;
  for (const auto& e : std::filesystem::directory_iterator(dir)) {
    if (!e.is_regular_file()) continue;
    auto img = load_small(e.path(), 1500);
    if (!img) continue;
    auto out = clip.run(*img);
    CHECK(out);
    ++scored;
    if (out->score < low) { low = out->score; low_name = e.path().filename().string(); }
  }
  std::printf("%d photos scored, lowest %s %.3f\n", scored, low_name.c_str(), low);
  CHECK_EQ(scored, 53);
  CHECK_EQ(low_name, std::string("DSC04036.JPG"));
  CHECK_NEAR(low, 0.436, 0.02);
}
