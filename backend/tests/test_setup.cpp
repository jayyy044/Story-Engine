// sniff_type: first bytes -> image type.
#include "check.h"
#include "setup/setup.h"

#include <string>

static std::string sniff(const char* bytes12) {
  return sniff_type(reinterpret_cast<const unsigned char*>(bytes12), 12);
}

int main() {
  CHECK_EQ(sniff("\xFF\xD8\xFF\xE0" "abcdefgh"), std::string("JPEG"));
  CHECK_EQ(sniff("\x89PNG\r\n\x1A\n" "abcd"), std::string("PNG"));
  CHECK_EQ(sniff("\0\0\0\x2C" "ftypheic"), std::string("HEIC"));
  CHECK_EQ(sniff("\0\0\0\x2C" "ftypheix"), std::string("HEIC"));
  CHECK_EQ(sniff("\0\0\0\x14" "ftypqt  "), std::string("SKIP"));  // a MOV video: ftyp, but not heic
  CHECK_EQ(sniff("hello, world"), std::string("SKIP"));

  const unsigned char jpeg_start[3] = {0xFF, 0xD8, 0xFF};
  CHECK_EQ(std::string(sniff_type(jpeg_start, 3)), std::string("SKIP"));  // too short to tell
  return 0;
}
