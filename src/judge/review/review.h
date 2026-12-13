#pragma once

#include <vector>
#include "setup/setup.h"
#include <optional>
#include <filesystem>

struct Flagged
{
    float median; //median of score of the photos
    float threshold; //the cutt off value
    std::vector<int> flagged; //the index of the images that were under
};
//Tunable ratio for cutoff
constexpr float kFlagRatio = 0.9f;
// Near-copy if distance <= this. distance = 1 - cosine (= 1 - dot, embeddings are unit length).
// 0.05 measured on Twin Peaks: the IMG_4401-4407 burst is one group; at 0.07 a must-keep photo
// (DSC04040) already falls into a group with a better-scoring shot.
constexpr float kMaxDist = 0.05f;
constexpr std::size_t kDim = 1024;





Flagged flag_low(const std::vector<Scored>& scored);

std::optional<std::vector<std::vector<int>>> similar_imgs(const std::filesystem::path& embedding_path);

bool store_review_data(const std::filesystem::path& file_path, const std::vector<Scored>& scored, const Flagged& flags, const std::vector<std::vector<int>>& groups);
                  