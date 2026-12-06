#pragma once
// Apple's rule: anything you get from a function with "Create" or "Copy" in its
// name, you must CFRelease. CFPtr does that for you when it goes out of scope
// (RAII), so every early `return std::nullopt` cleans up on its own.
//   CFPtr<CFURLRef> url(CFURLCreate...(...));   use url.get() to pass it on
// Only src/decode/decode.cpp uses it. Include it from .cpp/.mm files only, never
// from a header, so Apple types stay out of the rest of the program.

#include <CoreFoundation/CoreFoundation.h>

#include <memory>
#include <type_traits>

struct CFReleaser {
  void operator()(CFTypeRef p) const { if (p) CFRelease(p); }
};
template <class T>
using CFPtr = std::unique_ptr<std::remove_pointer_t<T>, CFReleaser>;
