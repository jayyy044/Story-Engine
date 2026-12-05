// dhash, hamming, sharpness on fake images built here (no photos needed).
#include "check.h"
#include "analyze/analyze.h"

#include <algorithm>
#include <cmath>
#include <functional>

// Grey image from a function f(x, y) -> 0..255.
static Image make(int w, int h, const std::function<double(int, int)>& f) {
  Image img;
  img.w = w;
  img.h = h;
  img.px.resize(static_cast<size_t>(w) * h * 4);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      uint8_t v = static_cast<uint8_t>(std::clamp(f(x, y), 0.0, 255.0));
      uint8_t* p = img.px.data() + (static_cast<size_t>(y) * w + x) * 4;
      p[0] = p[1] = p[2] = v;
    }
  return img;
}

static double grey(const Image& img, int x, int y) {
  return img.px[(static_cast<size_t>(y) * img.w + x) * 4];
}

// Box blur of radius r (simple, slow, fine for a test).
static Image blur(const Image& src, int r) {
  return make(src.w, src.h, [&](int x, int y) {
    double s = 0;
    int n = 0;
    for (int dy = -r; dy <= r; dy++)
      for (int dx = -r; dx <= r; dx++) {
        int xx = std::clamp(x + dx, 0, src.w - 1), yy = std::clamp(y + dy, 0, src.h - 1);
        s += grey(src, xx, yy);
        n++;
      }
    return s / n;
  });
}

int main() {
  const int W = 600, H = 400;
  auto checker = [](int x, int y) { return ((x / 8 + y / 8) % 2) ? 220.0 : 30.0; };
  auto scene = [](int x, int y) {  // smooth, uneven "landscape"
    return 128 + 60 * std::sin(x / 97.0) * std::cos(y / 61.0) + 40 * std::sin((x + y) / 41.0);
  };

  // --- hamming
  CHECK_EQ(hamming(0, 0), 0);
  CHECK_EQ(hamming(0, ~0ull), 64);
  CHECK_EQ(hamming(0b1011, 0b0001), 2);

  // --- dhash
  Image a = make(W, H, scene);
  CHECK_EQ(dhash(a), dhash(make(W, H, scene)));                            // same picture, same hash
  Image brighter = make(W, H, [&](int x, int y) { return scene(x, y) + 12; });
  CHECK(hamming(dhash(a), dhash(brighter)) <= 2);                          // brightness barely matters
  Image mirrored = make(W, H, [&](int x, int y) { return scene(W - 1 - x, y); });
  CHECK(hamming(dhash(a), dhash(mirrored)) >= 16);                         // a different picture differs a lot
  Image half_size = make(W / 2, H / 2, [&](int x, int y) { return scene(x * 2, y * 2); });
  CHECK(hamming(dhash(a), dhash(half_size)) <= 4);                         // resizing barely matters
  CHECK_EQ(dhash(Image{}), 0ull);                                          // empty image: no crash
  dhash(make(3, 2, scene));                                                // smaller than 9x8: no crash

  // --- sharpness
  double sharp = sharpness(make(W, H, checker));
  double blurry = sharpness(blur(make(W, H, checker), 4));
  CHECK(sharp > 0);
  CHECK(blurry < 0.3 * sharp);                                             // blur is caught
  CHECK_EQ(sharpness(make(W, H, [](int, int) { return 128.0; })), 0.0);    // all flat: 0
  CHECK_EQ(sharpness(make(2, 2, checker)), 0.0);                           // too small: 0, no crash

  // Sharp subject on a blurred background (left half sharp, right half blurred)
  // must still count as sharp: that is what scoring the 90th-percentile tile is for.
  Image blurred_checker = blur(make(W, H, checker), 4);
  Image bokeh = make(W, H, [&](int x, int y) { return x < W / 2 ? checker(x, y) : grey(blurred_checker, x, y); });
  CHECK(sharpness(bokeh) > 0.5 * sharp);
  return 0;
}
