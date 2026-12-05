#pragma once
// Numbers worked out from a photo's pixels. Plain C++: no Apple, no files.
// Every photo is analysed at the same size (long side 1500), so scores from
// different cameras can be compared.

#include <cstdint>

#include "decode/decode.h"

// 64-bit difference hash ("dHash"). Near-identical photos get hashes only a
// few bits apart; unrelated photos differ in about half the bits.
// Grey image -> averaged down to 9x8 -> in each row, is the pixel to the
// right brighter? 8 rows x 8 answers = 64 bits.
uint64_t dhash(const Image& img);

// How many bits differ between two hashes: 0 = identical, 64 = opposite.
int hamming(uint64_t a, uint64_t b);

// How sharp the photo is. The grey image is split into a 6x6 grid of tiles;
// flat tiles (sky, walls) are skipped; each other tile's score is the
// variance of its Laplacian (edge strength). The photo's score is the
// 90th-percentile tile, so a sharp subject on a blurred background still
// counts as sharp. 0 if every tile is flat.
double sharpness(const Image& img);
