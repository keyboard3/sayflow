#!/bin/bash
set -eu
cd "$(dirname "$0")"
sdk=models/jarvis/sdk
mkdir -p .build
c++ -arch arm64 -std=c++17 -O3 -DNDEBUG -DGGML_USE_CPU -dynamiclib -I"$sdk" jarvis_wake.cpp \
 "$sdk"/{libjarvis_lib,libggml,libggml-cpu,libggml-base}.a -framework Accelerate \
 -o .build/libwake.dylib
