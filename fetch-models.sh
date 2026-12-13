#!/bin/bash
# Download only when the operator explicitly requests model installation.
set -euo pipefail
cd "$(dirname "$0")"
base=https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models
name=sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17
mkdir -p .build models
tmp=$(mktemp -d .build/download.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
fetch() {
  curl --proto '=https' --proto-redir '=https' --fail --location --retry 2 --show-error --silent "$base/$1" -o "$tmp/$1"
  printf '%s  %s\n' "$2" "$tmp/$1" | shasum -a 256 -c -
}
for file in model.int8.onnx tokens.txt silero.onnx; do
  if [[ -e "models/$file" ]]; then
    echo "Refusing to overwrite models/$file. Move existing models first." >&2
    exit 1
  fi
done
fetch silero_vad.onnx 9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6
fetch "$name.tar.bz2" 7d1efa2138a65b0b488df37f8b89e3d91a60676e416f515b952358d83dfd347e
tar -xjf "$tmp/$name.tar.bz2" -C "$tmp" "$name/model.int8.onnx" "$name/tokens.txt"
cp "$tmp/$name/model.int8.onnx" "$tmp/$name/tokens.txt" models/
cp "$tmp/silero_vad.onnx" models/silero.onnx
