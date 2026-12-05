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

  // Capture time and camera. Expected seconds computed separately with Python's
  // calendar.timegm for 2026-07-12 12:45:38 and 12:57:40.
  CHECK_NEAR(sony->time, 1783860338.0, 0.0005);   // Sony: no sub-second
  CHECK_EQ(sony->make, std::string("SONY"));
  CHECK_EQ(sony->model, std::string("DSC-T100"));
  auto iphone = load_small(dir + "/IMG_4401.HEIC", 1500);
  CHECK(iphone);
  CHECK_NEAR(iphone->time, 1783861060.251, 0.0005);  // iPhone: .251 sub-second
  CHECK_EQ(iphone->model, std::string("iPhone 15"));
  auto shared = load_small(dir + "/IMG_6979.JPG", 1500);  // shared photo, no metadata
  CHECK(shared);
  CHECK_EQ(shared->time, -1.0);
  CHECK_EQ(shared->make, std::string(""));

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
