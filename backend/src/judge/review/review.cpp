// Accelerate's newer BLAS header; without this define cblas_sgemm is marked deprecated.
#define ACCELERATE_NEW_LAPACK
#include <Accelerate/Accelerate.h>
#include <vector>
#include "setup/setup.h"
#include "review.h"
#include <cstdio>
#include <fstream>
#include <iostream>
#include <algorithm>
#include <tuple>
#include <cstddef>
#include <filesystem>
#include <numeric>
#include <optional>


Flagged flag_low(const std::vector<Scored>& scored, float flag_ratio){
    std::vector<std::tuple<float,int>> img_scores;
    if (scored.empty()) return {0.0f, 0.0f, {}, flag_ratio};
    size_t n = scored.size();
    for (std::size_t i = 0; i < n; i++){
        img_scores.push_back({scored[i].score, i});
    }
    std::sort(img_scores.begin(), img_scores.end());
    float median {};
    if (n % 2 == 0) {
        float val1 = std::get<0>(img_scores[n / 2]);
        float val2 = std::get<0>(img_scores[(n / 2)-1]);
        median = ((val1 + val2) / 2);
    }
    else {
        median = std::get<0>(img_scores[n / 2]);
    }
    float cutoff = flag_ratio * median;
    Flagged result;
    result.median = median;
    result.threshold = cutoff;
    result.ratio = flag_ratio;
    for (std::size_t i = 0; i < n; i++){
        if (std::get<0>(img_scores[i]) >= cutoff){
            break;
        }
        result.flagged.push_back(std::get<1>(img_scores[i]));
        
    }
    return result;
}

static std::optional<std::vector<float>> read_embeddings(const std::filesystem::path& emb_path) {
  constexpr std::uintmax_t kRowBytes = kDim * sizeof(float);  // 4096
  std::error_code ec;
  std::uintmax_t size = std::filesystem::file_size(emb_path, ec);
  if (ec || size % kRowBytes != 0) {
    std::cerr << "Error: " << emb_path << " is missing or not whole rows of 1024 floats\n";
    return std::nullopt;
  }
  std::vector<float> E(size / sizeof(float));
  std::ifstream in(emb_path, std::ios::binary);
  if (!in.read(reinterpret_cast<char*>(E.data()), static_cast<std::streamsize>(size))) {
    std::cerr << "Error: could not read " << emb_path << "\n";
    return std::nullopt;
  }
  return E;
}

std::optional<std::vector<std::vector<int>>> similar_imgs(const std::filesystem::path& embedding_path) {
    auto E = read_embeddings(embedding_path);
    if (!E) return std::nullopt;

    const std::size_t n = E->size() / kDim;
    const auto& data = *E;

    // 1. Union-Find setup (each image starts in its own group)
    std::vector<int> parent(n);
    std::iota(parent.begin(), parent.end(), 0); // Fills with 0, 1, 2, ..., n-1

    auto find = [&](int x) {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]]; // Path compression
            x = parent[x];
        }
        return x;
    };

    auto unite = [&](int a, int b) {
        int root_a = find(a);
        int root_b = find(b);
        if (root_a != root_b) {
            // Keep the smaller index as the group representative
            if (root_a < root_b) parent[root_b] = root_a;
            else parent[root_a] = root_b;
        }
    };

    // 2. Compare each unique pair (i < j) once. All dot products come from one
    //    matrix multiply (Accelerate's cblas_sgemm), kBlock photos at a time:
    //    sim[r * n + j] = dot(photo i0 + r, photo j). The block keeps memory at
    //    kBlock x n floats (5 MB at 5,000 photos) instead of n x n (100 MB).
    constexpr std::size_t kBlock = 256;
    std::vector<float> sim(std::min(kBlock, n) * n);
    for (std::size_t i0 = 0; i0 < n; i0 += kBlock) {
        const std::size_t rows = std::min(kBlock, n - i0);
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans,
                    static_cast<int>(rows), static_cast<int>(n), static_cast<int>(kDim),
                    1.0f, data.data() + i0 * kDim, static_cast<int>(kDim),
                    data.data(), static_cast<int>(kDim),
                    0.0f, sim.data(), static_cast<int>(n));

        for (std::size_t r = 0; r < rows; ++r) {
            const std::size_t i = i0 + r;
            for (std::size_t j = i + 1; j < n; ++j) {
                float dist = 1.0f - sim[r * n + j];
                if (dist <= kMaxDist) {
                    unite(static_cast<int>(i), static_cast<int>(j));
                }
            }
        }
    }

    // 3. Collect connected components into groups
    std::vector<std::vector<int>> buckets(n);
    for (std::size_t i = 0; i < n; ++i) {
        buckets[find(static_cast<int>(i))].push_back(static_cast<int>(i));
    }

    std::vector<std::vector<int>> groups;
    for (auto& group : buckets) {
        // Only keep groups with 2+ near-copies (or remove `if (group.size() > 1)` to keep singletons)
        if (group.size() > 1) {
            groups.push_back(std::move(group));
        }
    }

    return groups;
}

 static std::optional<std::ofstream> create_review_file(const std::filesystem::path& file_path) {
  std::ofstream file(file_path);
  if (!file.is_open()) {
      std::cerr << "Error: Could not create file at " << file_path << "\n";
      return std::nullopt;
  }

  // Hand ownership of the open file to the caller
  return file;
}

bool store_review_data(const std::filesystem::path& file_path, const std::vector<Scored>& scored, const Flagged& flags, const std::vector<std::vector<int>>& groups, const char* scorer){
    auto review_file = create_review_file(file_path);
    if (!review_file) return false;
    std::ofstream& out = *review_file;

    // Positions -> quoted, escaped file names. A position past the end of scored
    // means embeddings.f32 and the list disagree: refuse rather than read garbage.
    bool bad_position = false;
    auto write_name = [&](int i) {
        if (i < 0 || static_cast<std::size_t>(i) >= scored.size()) { bad_position = true; return; }
        out << '"' << json_escape(scored[i].file) << '"';
    };

    char median[16], cutoff[16], ratio[16];
    std::snprintf(median, sizeof median, "%.4f", flags.median);
    std::snprintf(cutoff, sizeof cutoff, "%.4f", flags.threshold);
    std::snprintf(ratio, sizeof ratio, "%.4f", flags.ratio);
    out << R"({"median": )" << median << R"(, "flag_below": )" << cutoff
        << R"(, "flag_ratio": )" << ratio << R"(, "scorer": ")" << json_escape(scorer) << R"(", "flagged": [)";
    for (std::size_t k = 0; k < flags.flagged.size(); ++k) {
        if (k > 0) out << ", ";  // JSON allows no comma after the last item
        write_name(flags.flagged[k]);
    }
    out << R"(], "groups": [)";
    for (std::size_t g = 0; g < groups.size(); ++g) {
        if (g > 0) out << ", ";
        out << '[';
        for (std::size_t k = 0; k < groups[g].size(); ++k) {
            if (k > 0) out << ", ";
            write_name(groups[g][k]);
        }
        out << ']';
    }
    out << "]}\n";

    if (bad_position) {
        std::cerr << "Error: a photo position doesn't match the scored list; " << file_path << " is wrong\n";
        return false;
    }
    out.close();
    if (!out) {
        std::cerr << "Error: could not finish writing " << file_path << "\n";
        return false;
    }
    return true;
}
