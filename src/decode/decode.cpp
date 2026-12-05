#include "decode/decode.h"

#include <ImageIO/ImageIO.h>
#include <CoreGraphics/CoreGraphics.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <ctime>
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

// Text value for `key` in `dict`, or "" if the dict, the key, or a string isn't there.
// The value is borrowed ("Get"), so nothing to release.
static std::string get_string(CFDictionaryRef dict, CFStringRef key) {
  if (!dict) return "";
  const void* v = CFDictionaryGetValue(dict, key);
  if (!v || CFGetTypeID(v) != CFStringGetTypeID()) return "";
  char buf[256];
  if (!CFStringGetCString((CFStringRef)v, buf, sizeof buf, kCFStringEncodingUTF8)) return "";
  return buf;
}

// EXIF capture time -> seconds since 1970, with the sub-second as the fraction.
//   "2026:07:12 12:57:40" + "251"  ->  1783861060.251
// -1 if the time is missing or not a real date (some cameras write "0000:00:00 00:00:00").
// The camera's clock has no time zone, so this is "camera clock time"; only
// differences between photos from the same camera are meaningful.
static double parse_time(const std::string& text, const std::string& subsec) {
  int Y, M, D, h, m, s;
  if (std::sscanf(text.c_str(), "%d:%d:%d %d:%d:%d", &Y, &M, &D, &h, &m, &s) != 6) return -1;
  if (Y < 1970 || M < 1 || M > 12 || D < 1 || D > 31 || h > 23 || m > 59 || s > 60) return -1;
  std::tm t{};
  t.tm_year = Y - 1900;
  t.tm_mon = M - 1;
  t.tm_mday = D;
  t.tm_hour = h;
  t.tm_min = m;
  t.tm_sec = s;
  double secs = static_cast<double>(timegm(&t));
  // "251" means .251 and "05" means .05, so read it as digits after a decimal point.
  if (!subsec.empty() && std::all_of(subsec.begin(), subsec.end(), ::isdigit))
    secs += std::stod("0." + subsec);
  return secs;
}

// Sub-dictionary for `key` in `dict` (e.g. the {Exif} section), or nullptr.
static CFDictionaryRef get_dict(CFDictionaryRef dict, CFStringRef key) {
  if (!dict) return nullptr;
  const void* v = CFDictionaryGetValue(dict, key);
  if (!v || CFGetTypeID(v) != CFDictionaryGetTypeID()) return nullptr;
  return (CFDictionaryRef)v;
}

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

  // 6. Capture time and camera from the photo's metadata. Any of it can be
  //    missing (shared photos often have none): then it stays "".
  CFPtr<CFDictionaryRef> props(CGImageSourceCopyPropertiesAtIndex(src.get(), 0, nullptr));
  CFDictionaryRef exif = get_dict(props.get(), kCGImagePropertyExifDictionary);
  CFDictionaryRef tiff = get_dict(props.get(), kCGImagePropertyTIFFDictionary);
  std::string time_text = get_string(exif, kCGImagePropertyExifDateTimeOriginal);   // "2026:07:12 12:45:38"
  std::string subsec    = get_string(exif, kCGImagePropertyExifSubsecTimeOriginal); // "251", iPhone only
  img.make  = get_string(tiff, kCGImagePropertyTIFFMake);                            // "SONY"
  img.model = get_string(tiff, kCGImagePropertyTIFFModel);                           // "DSC-T100"
  img.time = parse_time(time_text, subsec);

  // 7. Nothing to release by hand: every CFPtr above releases itself here.
  return img;
}
