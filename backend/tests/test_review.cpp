// Layer 1: flag_low (low-score flags) and similar_imgs (near-copy groups).
// No model or photos needed: scores and embeddings are made up here.
#include "check.h"
#include "judge/review/review.h"

#include <unistd.h>

#include <cmath>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <random>
#include <string>
#include <vector>

namespace fs = std::filesystem;

// Writes rows of kDim floats as an embeddings.f32 file; returns its path.
static fs::path write_rows(const fs::path& dir, const char* name, const std::vector<float>& rows) {
  fs::path p = dir / name;
  std::ofstream out(p, std::ios::binary);
  out.write(reinterpret_cast<const char*>(rows.data()), std::streamsize(rows.size() * sizeof(float)));
  CHECK(out.good());
  return p;
}

static void normalize(float* v) {
  double ss = 0;
  for (std::size_t k = 0; k < kDim; ++k) ss += double(v[k]) * v[k];
  for (std::size_t k = 0; k < kDim; ++k) v[k] = float(v[k] / std::sqrt(ss));
}

int main() {
  // ---- flag_low ----------------------------------------------------------
  {  // empty list: nothing to flag, not an error
    Flagged f = flag_low({}, 0.9f);
    CHECK_EQ(f.median, 0.0f);
    CHECK_EQ(f.threshold, 0.0f);
    CHECK(f.flagged.empty());
  }
  {  // odd count: median is the middle score; flagged = positions, lowest score first
    std::vector<Scored> s = {{"A", 0.64f}, {"B", 0.20f}, {"C", 0.66f}, {"D", 0.30f}, {"E", 0.63f}};
    Flagged f = flag_low(s, 0.9f);
    CHECK_NEAR(f.median, 0.63, 1e-6);
    CHECK_NEAR(f.threshold, 0.9 * 0.63, 1e-6);
    CHECK(f.flagged == (std::vector<int>{1, 3}));  // B (0.20), then D (0.30)
    CHECK_EQ(s[1].file, std::string("B"));         // the input list is not reordered
  }
  {  // even count: median is the average of the two middle scores
    Flagged f = flag_low({{"a", 0.2f}, {"b", 0.6f}, {"c", 0.7f}, {"d", 0.8f}}, 0.9f);
    CHECK_NEAR(f.median, 0.65, 1e-6);
    CHECK(f.flagged == (std::vector<int>{0}));
  }
  {  // all photos equally good: nothing flagged
    Flagged f = flag_low({{"a", 0.6f}, {"b", 0.6f}, {"c", 0.6f}, {"d", 0.6f}}, 0.9f);
    CHECK(f.flagged.empty());
  }
  {  // a score exactly at the cutoff is not flagged (strict <)
    Flagged f = flag_low({{"a", 1.0f}, {"b", 1.0f}, {"c", 0.9f}}, 0.9f);
    CHECK_EQ(f.threshold, 0.9f);
    CHECK(f.flagged.empty());
  }
  {  // the ratio moves the cutoff: median 0.9, so 0.9 flags "a" (cutoff 0.81) and 0.8 flags nothing (cutoff 0.72)
    std::vector<Scored> s = {{"a", 0.8f}, {"b", 0.9f}, {"c", 1.0f}};
    CHECK(flag_low(s, 0.9f).flagged == (std::vector<int>{0}));
    Flagged f = flag_low(s, 0.8f);
    CHECK_NEAR(f.threshold, 0.72, 1e-6);
    CHECK_EQ(f.ratio, 0.8f);                       // flag_low carries the ratio it used, for review.json
    CHECK(f.flagged.empty());
  }

  // ---- similar_imgs ------------------------------------------------------
  char tmp[] = "/tmp/story_review_XXXXXX";
  CHECK(mkdtemp(tmp) != nullptr);
  const fs::path dir = tmp;

  // Bad files: nullopt, not a crash.
  CHECK(!similar_imgs(dir / "missing.f32"));
  CHECK(!similar_imgs(write_rows(dir, "cut.f32", std::vector<float>(kDim + 25))));  // cut off mid-row

  {  // empty file: no photos, no groups
    auto g = similar_imgs(write_rows(dir, "empty.f32", {}));
    CHECK(g && g->empty());
  }
  {  // the kMaxDist line: distance just under joins, just over doesn't.
    // Rows 0,1: cos = 1 - kMaxDist + 0.01. Rows 2,3: cos = 1 - kMaxDist - 0.01. Distinct axes,
    // so pairs across the two sets have cos 0.
    std::vector<float> rows(4 * kDim, 0.0f);
    auto set_pair = [&](int a, int b, int axis, float c) {
      rows[a * kDim + axis] = 1.0f;
      rows[b * kDim + axis] = c;
      rows[b * kDim + axis + 1] = std::sqrt(1.0f - c * c);
    };
    set_pair(0, 1, 0, 1.0f - kMaxDist + 0.01f);
    set_pair(2, 3, 2, 1.0f - kMaxDist - 0.01f);
    auto g = similar_imgs(write_rows(dir, "edge.f32", rows));
    CHECK(g);
    CHECK(*g == (std::vector<std::vector<int>>{{0, 1}}));
  }
  {  // 600 random photos with planted near-copies, several crossing the 256-row block
    // edges. A copy is the original plus a little noise (distance ~0.01); random
    // pairs sit near distance 1. 20 -> 500 -> 599 is a chain: one group of three.
    const int n = 600;
    std::mt19937 rng(7);
    std::normal_distribution<float> nd(0.0f, 1.0f), noise(0.0f, 0.005f);
    std::vector<float> rows(n * kDim);
    for (auto& v : rows) v = nd(rng);
    for (int i = 0; i < n; ++i) normalize(&rows[i * kDim]);
    for (auto [a, b] : {std::pair{10, 300}, {255, 256}, {20, 500}, {500, 599}, {100, 101}, {511, 512}}) {
      for (std::size_t k = 0; k < kDim; ++k) rows[b * kDim + k] = rows[a * kDim + k] + noise(rng);
      normalize(&rows[b * kDim]);
    }
    auto g = similar_imgs(write_rows(dir, "planted.f32", rows));
    CHECK(g);
    CHECK_EQ(g->size(), std::size_t(5));
    // Groups come out ordered by their smallest position; positions ascending inside.
    CHECK(*g == (std::vector<std::vector<int>>{{10, 300}, {20, 500, 599}, {100, 101}, {255, 256}, {511, 512}}));
  }

  // ---- store_review_data -------------------------------------------------
  {  // exact text: names (not positions), 4 decimals, no trailing commas, quotes escaped
    std::vector<Scored> s = {{"a.jpg", 0.7f}, {"say \"hi\".jpg", 0.3f}, {"c.jpg", 0.4f}, {"d.jpg", 0.7f}};
    Flagged f{0.55f, 0.495f, {1, 2}, 0.9f};
    std::vector<std::vector<int>> g = {{0, 3}, {1, 2}};
    fs::path p = dir / "review.json";
    CHECK(store_review_data(p, s, f, g, "a\"b"));  // a quote in the scorer must be escaped too
    std::ifstream in(p);
    std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    CHECK_EQ(text, std::string(
        R"({"median": 0.5500, "flag_below": 0.4950, "flag_ratio": 0.9000, "scorer": "a\"b", "flagged": ["say \"hi\".jpg", "c.jpg"], )"
        R"("groups": [["a.jpg", "d.jpg"], ["say \"hi\".jpg", "c.jpg"]]})" "\n"));
  }
  {  // nothing flagged, no groups: still valid JSON with empty lists
    CHECK(store_review_data(dir / "empty.json", {}, Flagged{0.0f, 0.0f, {}, 0.9f}, {}, "test"));
    std::ifstream in(dir / "empty.json");
    std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    CHECK_EQ(text, std::string(R"({"median": 0.0000, "flag_below": 0.0000, "flag_ratio": 0.9000, "scorer": "test", "flagged": [], "groups": []})" "\n"));
  }
  // A folder that doesn't exist: false, not a crash.
  CHECK(!store_review_data(dir / "no" / "such" / "review.json", {}, Flagged{0.0f, 0.0f, {}, 0.9f}, {}, "test"));
  // A position past the end of the list: false (list and embeddings disagree).
  CHECK(!store_review_data(dir / "bad.json", {{"a.jpg", 0.5f}}, Flagged{0.5f, 0.45f, {}, 0.9f}, {{0, 5}}, "test"));

  fs::remove_all(dir);
  return 0;
}
