#include "analyze/analyze.h"

#include <algorithm>
#include <bit>
#include <cmath>
#include <vector>

// Brightness of one pixel, 0-255: 0.299 R + 0.587 G + 0.114 B, in integer maths
// (77 + 150 + 29 = 256, so ">> 8" divides by 256).
static inline uint8_t luma(const uint8_t* p) {
  return static_cast<uint8_t>((77 * p[0] + 150 * p[1] + 29 * p[2] + 128) >> 8);
}

uint64_t dhash(const Image& img) {
  if (img.w <= 0 || img.h <= 0) return 0;

  // Average the grey image down to 9 wide x 8 tall: each cell is the mean of
  // its block of pixels (averaging, not picking one pixel, so noise and
  // resizing don't flip bits).
  double cell[8][9];
  for (int cy = 0; cy < 8; cy++) {
    int y0 = cy * img.h / 8, y1 = std::max((cy + 1) * img.h / 8, y0 + 1);
    y1 = std::min(y1, img.h);
    for (int cx = 0; cx < 9; cx++) {
      int x0 = cx * img.w / 9, x1 = std::max((cx + 1) * img.w / 9, x0 + 1);
      x1 = std::min(x1, img.w);
      double sum = 0;
      for (int y = y0; y < y1; y++) {
        const uint8_t* row = img.px.data() + (static_cast<size_t>(y) * img.w) * 4;
        for (int x = x0; x < x1; x++) sum += luma(row + x * 4);
      }
      cell[cy][cx] = sum / ((y1 - y0) * (x1 - x0));
    }
  }

  // One bit per neighbour pair: 1 if the right one is brighter.
  uint64_t hash = 0;
  for (int cy = 0; cy < 8; cy++)
    for (int cx = 0; cx < 8; cx++)
      hash = (hash << 1) | (cell[cy][cx + 1] > cell[cy][cx] ? 1u : 0u);
  return hash;
}

int hamming(uint64_t a, uint64_t b) {
  return std::popcount(a ^ b);  // XOR marks the differing bits, popcount counts them
}

double sharpness(const Image& img) {
  if (img.w < 3 || img.h < 3) return 0;

  // Grey copy: 1 byte per pixel (about 1.7 MB at 1500 x 1125).
  std::vector<uint8_t> g(static_cast<size_t>(img.w) * img.h);
  for (size_t i = 0; i < g.size(); i++) g[i] = luma(img.px.data() + i * 4);
  auto at = [&](int x, int y) { return static_cast<int>(g[static_cast<size_t>(y) * img.w + x]); };

  constexpr int kGrid = 6;            // 6 x 6 tiles
  constexpr double kFlatStdDev = 10;  // tiles with less grey variation than this are "flat"

  std::vector<double> scores;
  for (int ty = 0; ty < kGrid; ty++) {
    for (int tx = 0; tx < kGrid; tx++) {
      // Tile bounds, kept one pixel inside the image so every pixel has 4 neighbours.
      int x0 = std::max(tx * img.w / kGrid, 1), x1 = std::min((tx + 1) * img.w / kGrid, img.w - 1);
      int y0 = std::max(ty * img.h / kGrid, 1), y1 = std::min((ty + 1) * img.h / kGrid, img.h - 1);
      if (x1 <= x0 || y1 <= y0) continue;

      double n = 0, sum_g = 0, sum_g2 = 0, sum_l = 0, sum_l2 = 0;
      for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
          int v = at(x, y);
          // Laplacian: the 4 neighbours minus 4 x this pixel. Big where brightness
          // changes sharply (edges, texture), near 0 where it changes smoothly.
          int lap = at(x - 1, y) + at(x + 1, y) + at(x, y - 1) + at(x, y + 1) - 4 * v;
          n += 1;
          sum_g += v;
          sum_g2 += static_cast<double>(v) * v;
          sum_l += lap;
          sum_l2 += static_cast<double>(lap) * lap;
        }
      }
      double grey_var = sum_g2 / n - (sum_g / n) * (sum_g / n);
      if (std::sqrt(std::max(grey_var, 0.0)) < kFlatStdDev) continue;  // flat: says nothing about focus
      scores.push_back(sum_l2 / n - (sum_l / n) * (sum_l / n));       // variance of the Laplacian
    }
  }
  if (scores.empty()) return 0;

  // 90th-percentile tile (nearest rank).
  std::sort(scores.begin(), scores.end());
  size_t k = static_cast<size_t>(std::ceil(0.9 * scores.size())) - 1;
  return scores[k];
}
