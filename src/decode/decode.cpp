#include "decode/decode.h"

#include <ImageIO/ImageIO.h>
#include <CoreGraphics/CoreGraphics.h>

#include <memory>
#include <string>
#include <type_traits>

// Apple's rule: anything you get from a function with "Create" or "Copy" in its
// name, you must CFRelease. CFPtr does that for you when it goes out of scope
// (RAII), so every early `return std::nullopt` cleans up on its own.
//   CFPtr<CFURLRef> url(CFURLCreate...(...));   use url.get() to pass it on
struct CFReleaser {
  void operator()(CFTypeRef p) const { if (p) CFRelease(p); }
};
template <class T>
using CFPtr = std::unique_ptr<std::remove_pointer_t<T>, CFReleaser>;

std::optional<Image> load_small(const std::filesystem::path& path, int max_side) {
  if (max_side <= 0) return std::nullopt;

  // 1. Turn our path into Apple's file-location type.
  const std::string p = path.string();
  CFPtr<CFURLRef> url(CFURLCreateFromFileSystemRepresentation(
      nullptr,                                         // default allocator
      reinterpret_cast<const UInt8*>(p.c_str()),       // the path's characters
      static_cast<CFIndex>(p.size()),                  // how many characters
      false));                                         // a file, not a folder
  if (!url) return std::nullopt;

  // 2. Open the file. Nothing is decoded yet.
  CFPtr<CGImageSourceRef> src(CGImageSourceCreateWithURL(url.get(), nullptr));
  if (!src) return std::nullopt;

  // 3. Options for the small version.
  CFPtr<CFNumberRef> max_px(CFNumberCreate(nullptr, kCFNumberIntType, &max_side));
  if (!max_px) return std::nullopt;
  const void* keys[] = {
      kCGImageSourceCreateThumbnailFromImageAlways,  // decode the real photo, not the tiny preview inside the file
      kCGImageSourceCreateThumbnailWithTransform,    // apply the EXIF rotation: come out upright
      kCGImageSourceThumbnailMaxPixelSize,           // long side at most max_side (never enlarged)
  };
  const void* values[] = {kCFBooleanTrue, kCFBooleanTrue, max_px.get()};
  CFPtr<CFDictionaryRef> opts(CFDictionaryCreate(nullptr, keys, values, 3,
                                                 &kCFTypeDictionaryKeyCallBacks,
                                                 &kCFTypeDictionaryValueCallBacks));
  if (!opts) return std::nullopt;

  // 4. Decode, shrink and rotate in one call.
  CFPtr<CGImageRef> small(CGImageSourceCreateThumbnailAtIndex(src.get(), 0, opts.get()));
  if (!small) return std::nullopt;

  // 5. Copy the pixels into our own buffer: draw the image into a bitmap
  //    that writes straight into img.px, 4 bytes per pixel (R, G, B, unused).
  //    sRGB so every camera's colours land on the same scale
  //    (iPhones shoot in Display P3).
  Image img;
  img.w = static_cast<int>(CGImageGetWidth(small.get()));
  img.h = static_cast<int>(CGImageGetHeight(small.get()));
  if (img.w <= 0 || img.h <= 0) return std::nullopt;
  img.px.resize(static_cast<size_t>(img.w) * img.h * 4);

  CFPtr<CGColorSpaceRef> srgb(CGColorSpaceCreateWithName(kCGColorSpaceSRGB));
  if (!srgb) return std::nullopt;
  CFPtr<CGContextRef> ctx(CGBitmapContextCreate(img.px.data(), img.w, img.h,
                                                8,                                    // bits per colour
                                                static_cast<size_t>(img.w) * 4,       // bytes per row
                                                srgb.get(), kCGImageAlphaNoneSkipLast));
  if (!ctx) return std::nullopt;
  CGContextDrawImage(ctx.get(), CGRectMake(0, 0, img.w, img.h), small.get());

  // 6. Nothing to release by hand: every CFPtr above releases itself here.
  return img;
}
