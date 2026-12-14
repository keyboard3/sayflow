#!/bin/bash
set -euo pipefail
umask 077
samples=$(cd "${1:?Pass a directory of 16 kHz mono WAV samples}" && pwd)
cd "$(dirname "$0")"
rev=cf63c1eee92d8731e9eceab1dae683c4e6c24858
cache="$PWD/.build/jarvis-$rev"
out="$PWD/models/jarvis"
mkdir -p "$cache" "$out/sdk"
fetch() {
  if [[ ! -s "$1" ]]; then
    curl -fsSL --max-time 1800 "$2" -o "$1.part"
    mv "$1.part" "$1"
  fi
  echo "$3  $1" | shasum -a 256 -c -
}
fetch "$cache/src.tar.gz" "https://codeload.github.com/LokalOptima/jarvis/tar.gz/$rev" 8a94f0a83200a7b3d1a13f2ad6be18a2598909d23f8b8300c90db894c3de2fa0
tar -xzf "$cache/src.tar.gz" -C "$cache" --strip-components=1
for name in ggml-tiny-Q8.bin silero_vad.bin; do
  fetch "$out/$name" "https://github.com/LokalOptima/jarvis/releases/download/models-v1/$name" "$(awk -v n="$name" '$2==n {print $1}' "$cache/SHA256SUMS")"
done
cmake -S "$cache" -B "$cache/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=/opt/homebrew -DWHISPER_COREML=OFF
cmake --build "$cache/build" -j4 --target encode jarvis_lib
cp "$cache"/src/{detect,whisper,vad_ggml}.h "$cache"/lib/ggml/include/*.h "$cache"/build/libjarvis_lib.a "$cache"/build/lib/ggml/src/{libggml,libggml-base,libggml-cpu}.a "$cache"/LICENSE* "$out/sdk/"
mkdir -p "$cache/.cache/jarvis"
ln -sf "$out/ggml-tiny-Q8.bin" "$cache/.cache/jarvis/ggml-tiny-Q8.bin"
HOME="$cache" .venv/bin/python -I -B - "$cache" "$samples" "$out" <<'PY'
import sys, shutil, wave
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from jarvis.enroll import _build_keyword, TEMPLATES_DIR
samples, out = map(Path, sys.argv[2:])
for path in samples.glob('*.wav'):
    with wave.open(str(path)) as wav:
        if wav.getparams()[:3] != (1, 2, 16000):
            sys.exit('Expected mono 16-bit PCM at 16 kHz')
if not _build_keyword(samples):
    sys.exit('Unable to create template. Check your WAV clips.')
target = out / 'wake.tiny-Q8.bin'
shutil.copyfile(TEMPLATES_DIR / (samples.name + '.tiny-Q8.bin'), target)
target.chmod(0o600)
PY
