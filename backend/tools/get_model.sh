#!/bin/sh
# Downloads models/clipiqa_img.onnx (the output of tools/export_clipiqa.py) from the
# GitHub Release and keeps it only if its SHA-256 matches. Run once after cloning.
set -eu
url=https://github.com/jayyy044/Story-Engine/releases/download/model-clipiqa-v1/clipiqa_img.onnx
sha=ebc872d2ee5a20e306d1c882f44f2fb015034e263ec54e11b7212a7c91590845
out="$(dirname "$0")/../models/clipiqa_img.onnx"

if [ -f "$out" ] && echo "$sha  $out" | shasum -a 256 -c - >/dev/null 2>&1; then
  echo "already have $out"; exit 0
fi
mkdir -p "$(dirname "$out")"
curl -fL --retry 3 -o "$out.part" "$url"
if ! echo "$sha  $out.part" | shasum -a 256 -c - >/dev/null 2>&1; then
  rm -f "$out.part"; echo "checksum mismatch: download deleted" >&2; exit 1
fi
mv "$out.part" "$out"
echo "saved $out"
