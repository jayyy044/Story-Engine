// load_small: file -> small upright pixels.
#include "check.h"
#include "decode/decode.h"

#include <cstdlib>
#include <fstream>
#include <string>

int main() {
  // Not an image, and a bad size: no crash, just nullopt.
  const std::string junk = std::string(std::getenv("TMPDIR") ? std::getenv("TMPDIR") : "/tmp") + "/story_test_junk.jpg";
  std::ofstream(junk) << "this is not a photo";
  CHECK(!load_small(junk, 1500));
  CHECK(!load_small("/no/such/file.jpg", 1500));
  std::remove(junk.c_str());

  // The rest needs the owner's photos.
  const std::string dir = SKIP_UNLESS_ENV("STORY_TWIN_PEAKS_DIR");

  // Sony JPEG stored sideways (EXIF orientation 6): must come out upright and tall.
  auto sony = load_small(dir + "/DSC04040.JPG", 1500);
  CHECK(sony);
  CHECK_EQ(sony->w, 1125);
  CHECK_EQ(sony->h, 1500);
  CHECK_EQ(sony->px.size(), size_t(1125) * 1500 * 4);
  CHECK(!load_small(dir + "/DSC04040.JPG", 0));

  // iPhone HEIC (orientation 6): upright and tall, long side 1500.
  auto heic = load_small(dir + "/IMG_4401.HEIC", 1500);
  CHECK(heic);
  CHECK_EQ(heic->h, 1500);
  CHECK(heic->w < heic->h);

  // A different max_side is honoured.
  auto small = load_small(dir + "/DSC04040.JPG", 400);
  CHECK(small);
  CHECK_EQ(small->h, 400);
  return 0;
}
