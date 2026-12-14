#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
app="$PWD/.build/SayFlow.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for file in models/{model.int8.onnx,silero.onnx,tokens.txt}; do
  if [[ ! -s "$file" ]]; then
    echo "Missing $file. See README.md for model setup." >&2
    exit 1
  fi
done
wake="$app/Contents/Resources/models/jarvis"
lib="$app/Contents/Frameworks/libwake.dylib"
if [[ "${SAYFLOW_JARVIS:-0}" == 1 ]]; then
  bash build_wake.sh
  mkdir -p "$wake" "$app/Contents/Frameworks"
  cp models/jarvis/{ggml-tiny-Q8,silero_vad,wake.tiny-Q8}.bin "$wake/"
  chmod 600 "$wake/wake.tiny-Q8.bin"
  cp .build/libwake.dylib "$lib"
  codesign --force --sign "${SAYFLOW_SIGN_IDENTITY:--}" --timestamp=none "$lib"
elif [[ -d "$wake" || -f "$lib" ]]; then
  rm -f "$lib" "$wake"/{ggml-tiny-Q8,silero_vad,wake.tiny-Q8}.bin
  if [[ -d "$wake" ]]; then rmdir "$wake"; fi
fi
swiftc -target arm64-apple-macosx14.2 -O main.swift Ear.swift Target.swift Card.swift -o "$app/Contents/MacOS/SayFlow"
python3 make_tone.py "$app/Contents/Resources/sent.wav"
cp listen.py "$app/Contents/Resources/"
printf '%s\n' "$PWD/.venv/bin/python" > "$app/Contents/Resources/python-path"
mkdir -p "$app/Contents/Resources/models"
cp models/{model.int8.onnx,silero.onnx,tokens.txt} "$app/Contents/Resources/models/"
if [[ -s models/ready.wav ]]; then
  cp models/ready.wav "$app/Contents/Resources/models/ready.wav"
else
  python3 make_tone.py "$app/Contents/Resources/models/ready.wav" ready
fi
events=$(.venv/bin/python -I -B "$app/Contents/Resources/listen.py" "$app/Contents/Resources/models" </dev/null)
grep -x ready <<<"$events"
if [[ "${SAYFLOW_JARVIS:-0}" == 1 ]]; then grep -x dual <<<"$events"; fi
python3 - <<'PY'
import os,pathlib,plistlib
info=dict(SayFlowBridge=os.getenv("SAYFLOW_BRIDGE")=="1",CFBundleExecutable='SayFlow',CFBundleName='SayFlow',CFBundleDisplayName='SayFlow',CFBundleIdentifier='local.sayflow.voice',CFBundleVersion='1',CFBundleShortVersionString='0.1.0',CFBundlePackageType='APPL',LSMinimumSystemVersion='14.2',LSUIElement=True,LSMultipleInstancesProhibited=True,NSMicrophoneUsageDescription='在 Mac 本地识别唤醒词和控制口令。SayFlow 不保存录音。',NSAccessibilityUsageDescription='核对输入框，启动微信听写，按口令输入、发送或补全。')
pathlib.Path('.build/SayFlow.app/Contents/Info.plist').write_bytes(plistlib.dumps(info))
PY
if [[ -n "${SAYFLOW_SIGN_IDENTITY:-}" ]]; then
  if [[ ! "$SAYFLOW_SIGN_IDENTITY" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "SAYFLOW_SIGN_IDENTITY must be a 40-digit certificate SHA-1 fingerprint." >&2
    exit 1
  fi
  requirement="identifier \"local.sayflow.voice\" and certificate leaf = H\"$SAYFLOW_SIGN_IDENTITY\""
  codesign --force --sign "$SAYFLOW_SIGN_IDENTITY" --timestamp=none -r="designated => $requirement" "$app"
  codesign --verify --strict --verbose -R="$requirement" "$app"
else
  codesign --force --sign - "$app"
  codesign --verify --strict --verbose "$app"
fi
