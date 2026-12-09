// Clip: loads the CLIP model once, or reports why it couldn't.
// The real-model check needs models/clipiqa_img.onnx (tools/get_model.sh), otherwise skipped.
#include "check.h"
#include "judge/clip.h"

#include <cstdio>
#include <filesystem>

int main() {
  // A missing file and a file that isn't a model: not ok, no crash.
  CHECK(!Clip("/no/such/model.onnx").ok());
  CHECK(!Clip(__FILE__).ok());

  if (!std::filesystem::exists(STORY_CLIP_MODEL)) {
    std::printf("SKIP: no model at %s (run tools/get_model.sh)\n", STORY_CLIP_MODEL);
    return 77;
  }
  CHECK(Clip(STORY_CLIP_MODEL).ok());
}
