#pragma once
// Tiny test macros. Each tests/test_*.cpp has its own main().
// Exit codes: 0 = pass, 1 = fail, 77 = skipped (CTest SKIP_RETURN_CODE).
//
//   CHECK(p != nullptr);
//   CHECK_EQ(a.used(), 0u);                  // prints both values on failure
//   CHECK_NEAR(psnr, 35.0, 0.5);
//   const char* dir = SKIP_UNLESS_ENV("STORY_TWIN_PEAKS_DIR");

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <iostream>

#define CHECK(cond)                                                              \
  do {                                                                           \
    if (!(cond)) {                                                               \
      std::fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__,      \
                   #cond);                                                       \
      std::exit(1);                                                              \
    }                                                                            \
  } while (0)

// Both sides need operator<< (numbers, std::string, const char*).
#define CHECK_EQ(a, b)                                                           \
  do {                                                                           \
    auto&& check_a_ = (a);                                                       \
    auto&& check_b_ = (b);                                                       \
    if (!(check_a_ == check_b_)) {                                               \
      std::cerr << __FILE__ << ":" << __LINE__ << ": CHECK_EQ failed: " #a       \
                << " == " #b "\n  left:  [" << check_a_ << "]\n  right: ["       \
                << check_b_ << "]\n";                                            \
      std::exit(1);                                                              \
    }                                                                            \
  } while (0)

// Fails on NaN too: !(NaN <= eps) is true.
#define CHECK_NEAR(a, b, eps)                                                    \
  do {                                                                           \
    double check_a_ = (a), check_b_ = (b), check_e_ = (eps);                     \
    if (!(std::fabs(check_a_ - check_b_) <= check_e_)) {                         \
      std::fprintf(stderr,                                                       \
                   "%s:%d: CHECK_NEAR failed: %s ~ %s\n  left: %.9g  right: "    \
                   "%.9g  eps: %.9g\n",                                          \
                   __FILE__, __LINE__, #a, #b, check_a_, check_b_, check_e_);    \
      std::exit(1);                                                              \
    }                                                                            \
  } while (0)

// Tests that need the owner's private photos call this first: when the
// variable is unset or empty the test is reported as skipped, not failed.
inline const char* skip_unless_env(const char* name) {
  const char* v = std::getenv(name);
  if (!v || !*v) {
    std::printf("SKIP: set %s to run this test\n", name);
    std::exit(77);
  }
  return v;
}
#define SKIP_UNLESS_ENV(name) skip_unless_env(name)
