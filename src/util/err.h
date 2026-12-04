#pragma once
// How any decode/IO step can fail. Shared by the decoders, ingest and the CLI.

enum class Err { Ok, NotImage, Unsupported, Truncated, Corrupt, TooLarge, Io };

inline const char* err_name(Err e) {
  switch (e) {
    case Err::Ok: return "ok";
    case Err::NotImage: return "not_image";
    case Err::Unsupported: return "unsupported";
    case Err::Truncated: return "truncated";
    case Err::Corrupt: return "corrupt";
    case Err::TooLarge: return "too_large";
    case Err::Io: return "io";
  }
  return "?";
}
