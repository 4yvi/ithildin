#!/usr/bin/env bash
# Builds the native engines the app links or bundles, into ./Vendor (not committed):
#   Vendor/whisper.xcframework   whisper.cpp (speech to text), linked into the app
#   Vendor/bin/llama-server      llama.cpp server (summaries), bundled next to the app
#   Vendor/onnxruntime.xcframework   ONNX Runtime as Microsoft has built it, for the helper that runs GigaAM
# Needs: cmake (`brew install cmake` or `uv tool install cmake`), Xcode command line tools, Apple Silicon.
# Usage: scripts/build-native.sh        (set WORK=/some/dir to keep the clones between runs)
set -euo pipefail

WHISPER_TAG="${WHISPER_TAG:-v1.9.6}"
LLAMA_TAG="${LLAMA_TAG:-v1.1.1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-$ROOT/.build-native}"
VENDOR="$ROOT/Vendor"
JOBS="$(sysctl -n hw.ncpu)"

command -v cmake >/dev/null || { echo "cmake not found. Install: brew install cmake" >&2; exit 1; }
[ "$(uname -m)" = "arm64" ] || { echo "Apple Silicon is required." >&2; exit 1; }

COMMON=(-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_OSX_ARCHITECTURES=arm64
        -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
        # Apple clang 14 (Xcode 14) does not know -mcpu=native.
        -DGGML_NATIVE=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_METAL_USE_BF16=OFF)

# The names of the source files stay in the libraries. They need not tell where this machine keeps them.
for language in C CXX OBJC OBJCXX ASM; do COMMON+=("-DCMAKE_${language}_FLAGS=-ffile-prefix-map=$WORK/="); done

# The commits the tags stand for, the same as in the libraries in use. A tag can be moved.
# With other tags give their commits too.
WHISPER_COMMIT="${WHISPER_COMMIT:-96ec4d9823e9d0211944172da35f9f29134af990}"
LLAMA_COMMIT="${LLAMA_COMMIT:-1579b02545274244eb159d204218d8dfab37baf0}"

clone() { # name repo tag commit
    if [ ! -d "$WORK/$1/.git" ]; then
        mkdir -p "$WORK"
        git clone --quiet --depth 1 --branch "$3" "https://github.com/ggml-org/$2.git" "$WORK/$1"
    fi
    local head
    head="$(git -C "$WORK/$1" rev-parse HEAD)"
    case "$head" in
        "$4"*) ;;
        *) echo "$1: $3 is commit $head, expected $4" >&2; exit 1 ;;
    esac
}

mkdir -p "$VENDOR/bin"

# ---- whisper.cpp -> static xcframework
clone whisper.cpp whisper.cpp "$WHISPER_TAG" "$WHISPER_COMMIT"
cmake -S "$WORK/whisper.cpp" -B "$WORK/whisper.cpp/build" "${COMMON[@]}" \
    -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF >/dev/null
cmake --build "$WORK/whisper.cpp/build" -j "$JOBS"

B="$WORK/whisper.cpp/build"
STAGE="$WORK/whisper-stage"
rm -rf "$STAGE" "$VENDOR/whisper.xcframework"
mkdir -p "$STAGE/headers"
libtool -static -o "$STAGE/libwhisper_all.a" \
    "$B/src/libwhisper.a" "$B/ggml/src/libggml.a" "$B/ggml/src/libggml-base.a" "$B/ggml/src/libggml-cpu.a" \
    "$B/ggml/src/ggml-blas/libggml-blas.a" "$B/ggml/src/ggml-metal/libggml-metal.a"
cp "$WORK/whisper.cpp/include/whisper.h" "$WORK/whisper.cpp/ggml/include/"*.h "$STAGE/headers/"
cat > "$STAGE/headers/module.modulemap" <<'MODULEMAP'
module CWhisper {
    header "whisper.h"
    link "c++"
    link framework "Accelerate"
    link framework "Metal"
    link framework "MetalKit"
    link framework "Foundation"
    export *
}
MODULEMAP
xcodebuild -create-xcframework -library "$STAGE/libwhisper_all.a" -headers "$STAGE/headers" \
    -output "$VENDOR/whisper.xcframework" >/dev/null

# ---- llama.cpp -> llama-server (separate process: it cannot share a binary with whisper.cpp, both embed ggml)
clone llama.cpp llama.cpp "$LLAMA_TAG" "$LLAMA_COMMIT"
cmake -S "$WORK/llama.cpp" -B "$WORK/llama.cpp/build" "${COMMON[@]}" \
    -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=ON -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF >/dev/null
cmake --build "$WORK/llama.cpp/build" -j "$JOBS" --target llama-server
cp "$WORK/llama.cpp/build/bin/llama-server" "$VENDOR/bin/llama-server"

# ---- ONNX Runtime -> dynamic xcframework
ORT_VERSION=1.32.0
ORT_NAME="onnxruntime-osx-arm64-$ORT_VERSION"
ORT_SHA256=8ddca23f532b9d4fbb279ba9b08dab6c0ac94fdc9aec2eb44a1db7049216c043
ORT_ARCHIVE="$WORK/$ORT_NAME.tgz"
mkdir -p "$WORK"
if [ ! -f "$ORT_ARCHIVE" ]; then
    curl -fsSL --max-time 900 -o "$ORT_ARCHIVE.part" \
        "https://github.com/microsoft/onnxruntime/releases/download/v$ORT_VERSION/$ORT_NAME.tgz"
    mv "$ORT_ARCHIVE.part" "$ORT_ARCHIVE"
fi
echo "$ORT_SHA256  $ORT_ARCHIVE" | shasum -a 256 -c - >/dev/null || { echo "$ORT_ARCHIVE is not the expected file" >&2; exit 1; }
STAGE="$WORK/onnxruntime-stage"
rm -rf "$STAGE" "$VENDOR/onnxruntime.xcframework"
# The headers have a folder of their own: whisper.xcframework has a module map in the same place.
mkdir -p "$STAGE/unpacked" "$STAGE/lib" "$STAGE/headers/OnnxRuntimeC"
tar -xzf "$ORT_ARCHIVE" -C "$STAGE/unpacked"
S="$STAGE/unpacked/$ORT_NAME"
# Named like its install name, so that the loader finds it.
cp "$S/lib/libonnxruntime.$ORT_VERSION.dylib" "$STAGE/lib/libonnxruntime.1.dylib"
cp "$S"/include/{onnxruntime_c_api,onnxruntime_ep_c_api,onnxruntime_error_code}.h "$STAGE/headers/OnnxRuntimeC/"
cat > "$STAGE/headers/OnnxRuntimeC/module.modulemap" <<'MODULEMAP'
module OnnxRuntimeC {
    header "onnxruntime_c_api.h"
    export *
}
MODULEMAP
xcodebuild -create-xcframework -library "$STAGE/lib/libonnxruntime.1.dylib" -headers "$STAGE/headers" \
    -output "$VENDOR/onnxruntime.xcframework" >/dev/null

echo "Built: $VENDOR"
ls -la "$VENDOR" "$VENDOR/bin"
