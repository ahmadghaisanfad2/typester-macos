#!/bin/bash
# Builds llama.cpp and whisper.cpp as one static XCFramework.
#
#   llama.cpp   on-device dictation cleanup (LlamaCleanupEngine)
#   whisper.cpp the Local provider's second engine, for Whisper ggml `.bin`
#               models the user already has on disk (WhisperCppEngine)
#
# Output: Vendor/llama/llama.xcframework (git-ignored), Swift module `llama`
# exposing both llama.h and whisper.h. Package.swift links it into
# TypesterCore when it exists, and defines TYPESTER_WHISPERCPP when the
# framework carries whisper.h. Without it Alir still builds: Cleanup says it is
# not part of this build and only WhisperKit models can be used.
#
# One ggml for both: whisper.cpp only adds its bundled ggml when no `ggml`
# target exists yet, so a parent CMake project that adds llama.cpp first
# compiles whisper.cpp against llama.cpp's ggml. Two copies of ggml in one
# binary would collide on every ggml_* symbol. The whisper.cpp commit is pinned
# close to the llama.cpp release so the ggml APIs match; when bumping either,
# check that whisper.cpp still compiles against llama.cpp's ggml.
#
# Why static and built here instead of llama.cpp's prebuilt XCFramework: that
# one is a dynamic framework, and a hardened-runtime app signed with the
# self-signed "Typester Developer" identity has no Team ID, so library
# validation refuses to load any embedded dylib ("mapping process and mapped
# file (non-platform) have different Team IDs"). Linking statically puts the
# code inside the signed executable.
#
# One build per architecture, then lipo: ggml picks its CPU kernels from
# CMAKE_OSX_ARCHITECTURES and falls back to slow generic C for a multi-arch
# value. x86_64 gets ggml's non-native defaults (AVX2, FMA, F16C, BMI2), which
# every Intel Mac that runs macOS 13 has.
#
# No BLAS backend: ggml-blas calls Accelerate's new cblas interface, which
# exists only from macOS 13.3, and Alir supports 13.0. Metal does the heavy
# lifting on Apple Silicon; Intel Macs use ggml's own CPU kernels.
#
# Both sources are pinned and verified before use. Re-runs are free once the
# stamp for this pair exists.
set -euo pipefail

LLAMA_TAG="b13004"
LLAMA_SHA256="e9b39d076b6d5c44f2e2b712756ca7598a4fcca0babe2b6604c825b8474d2098"
WHISPER_COMMIT="197887742188b0ca0368e350b6815e57a80e1375"   # master, 2026-12-01 (v1.9.6-dev)
WHISPER_SHA256="8c3f3a14c50f38b0cd32856118200d346add3407706fa663b7fd9ce95960510e"
MACOS_MIN="13.0"
ARCHS=(arm64 x86_64)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
OUT_DIR="$PROJECT_DIR/Vendor/llama"
XCFRAMEWORK="$OUT_DIR/llama.xcframework"
BUILD_ID="$LLAMA_TAG-whisper-${WHISPER_COMMIT:0:10}"
STAMP="$OUT_DIR/.built-$BUILD_ID"
WORK="$PROJECT_DIR/.build/native-$BUILD_ID"

if [[ -f "$STAMP" && -d "$XCFRAMEWORK" ]]; then
    echo "==> llama.cpp $LLAMA_TAG + whisper.cpp ${WHISPER_COMMIT:0:10} already built: $XCFRAMEWORK"
    exit 0
fi

command -v cmake >/dev/null 2>&1 || { echo "ERROR: cmake is required (brew install cmake)." >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "ERROR: Xcode is required." >&2; exit 1; }

mkdir -p "$WORK"

# fetch <name> <url> <sha256> <dest-dir>
fetch() {
    local name="$1" url="$2" sha="$3" dest="$4"
    local tarball="$WORK/$name.tar.gz"
    if [[ ! -f "$tarball" ]]; then
        echo "==> Downloading $name..."
        curl -fL --retry 3 -o "$tarball.part" "$url"
        mv "$tarball.part" "$tarball"
    fi
    local actual
    actual="$(shasum -a 256 "$tarball" | awk '{print $1}')"
    if [[ "$actual" != "$sha" ]]; then
        rm -f "$tarball"
        echo "ERROR: $name tarball checksum mismatch ($actual)." >&2
        exit 1
    fi
    rm -rf "$dest"
    mkdir -p "$dest"
    # IDE folders and submodule stubs are not needed and some sandboxes refuse them.
    tar -xzf "$tarball" -C "$dest" --strip-components 1 --exclude '.idea' --exclude '.gitmodules'
}

LLAMA_SRC="$WORK/src/llama.cpp"
WHISPER_SRC="$WORK/src/whisper.cpp"
fetch "llama.cpp-$LLAMA_TAG" "https://github.com/ggml-org/llama.cpp/archive/refs/tags/$LLAMA_TAG.tar.gz" "$LLAMA_SHA256" "$LLAMA_SRC"
fetch "whisper.cpp-${WHISPER_COMMIT:0:10}" "https://github.com/ggml-org/whisper.cpp/archive/$WHISPER_COMMIT.tar.gz" "$WHISPER_SHA256" "$WHISPER_SRC"

SUPER="$WORK/super"
mkdir -p "$SUPER"
cat > "$SUPER/CMakeLists.txt" << 'EOF'
cmake_minimum_required(VERSION 3.14)
project(alir_native C CXX)
# llama.cpp first: it adds ggml, and whisper.cpp then builds against that ggml.
add_subdirectory(${LLAMA_SRC} llama)
add_subdirectory(${WHISPER_SRC} whisper)
EOF

JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
WARN_FLAGS="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument -Wno-deprecated-declarations"
STAGE="$WORK/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/Headers"
SLICES=()

for ARCH in "${ARCHS[@]}"; do
    echo "==> Building llama.cpp $LLAMA_TAG + whisper.cpp ${WHISPER_COMMIT:0:10} ($ARCH, macOS $MACOS_MIN)..."
    BUILD="$WORK/build-$ARCH"
    rm -rf "$BUILD"
    cmake -S "$SUPER" -B "$BUILD" -G "Unix Makefiles" \
        -DCMAKE_BUILD_TYPE=Release \
        -DLLAMA_SRC="$LLAMA_SRC" \
        -DWHISPER_SRC="$WHISPER_SRC" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
        -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
        -DCMAKE_C_FLAGS="$WARN_FLAGS" \
        -DCMAKE_CXX_FLAGS="$WARN_FLAGS" \
        -DBUILD_SHARED_LIBS=OFF \
        -DLLAMA_BUILD_APP=OFF \
        -DLLAMA_BUILD_COMMON=OFF \
        -DLLAMA_BUILD_EXAMPLES=OFF \
        -DLLAMA_BUILD_TOOLS=OFF \
        -DLLAMA_BUILD_TESTS=OFF \
        -DLLAMA_BUILD_SERVER=OFF \
        -DLLAMA_BUILD_MTMD=OFF \
        -DLLAMA_OPENSSL=OFF \
        -DWHISPER_BUILD_EXAMPLES=OFF \
        -DWHISPER_BUILD_TESTS=OFF \
        -DWHISPER_BUILD_SERVER=OFF \
        -DWHISPER_COREML=OFF \
        -DWHISPER_SDL2=OFF \
        -DWHISPER_CURL=OFF \
        -DGGML_METAL=ON \
        -DGGML_METAL_EMBED_LIBRARY=ON \
        -DGGML_BLAS=OFF \
        -DGGML_NATIVE=OFF \
        -DGGML_OPENMP=OFF \
        >/dev/null
    cmake --build "$BUILD" --target llama whisper -j "$JOBS" >/dev/null

    LIBS=()
    while IFS= read -r lib; do LIBS+=("$lib"); done < <(
        find "$BUILD" -name 'lib*.a' \( -path '*/ggml/src/*' -o -path '*/llama/src/*' -o -path '*/llama/vendor/*' -o -name 'libwhisper.a' \) | sort
    )
    if [[ ${#LIBS[@]} -eq 0 ]]; then
        echo "ERROR: no static libraries were produced for $ARCH." >&2
        exit 1
    fi
    printf '    %s\n' "${LIBS[@]##*/}"
    libtool -static -no_warning_for_no_symbols -o "$STAGE/libllama-$ARCH.a" "${LIBS[@]}"
    SLICES+=("$STAGE/libllama-$ARCH.a")
done

echo "==> Packaging static XCFramework..."
lipo -create "${SLICES[@]}" -output "$STAGE/libllama.a"
lipo -info "$STAGE/libllama.a"

# Exactly one copy of ggml: a duplicate strong symbol here means whisper.cpp
# brought its own ggml along.
DUPLICATES="$(nm -m -g -U -arch arm64 "$STAGE/libllama.a" 2>/dev/null | grep ' external ' | grep -v 'weak' | awk '{print $NF}' | sort | uniq -d | head -5)"
if [[ -n "$DUPLICATES" ]]; then
    echo "ERROR: duplicate symbols in the combined library:" >&2
    echo "$DUPLICATES" >&2
    exit 1
fi

cp "$LLAMA_SRC/include/llama.h" "$STAGE/Headers/"
cp "$LLAMA_SRC"/ggml/include/*.h "$STAGE/Headers/"
cp "$WHISPER_SRC/include/whisper.h" "$STAGE/Headers/"
cat > "$STAGE/Headers/module.modulemap" << 'EOF'
module llama {
    header "llama.h"
    header "whisper.h"
    link "c++"
    link framework "Accelerate"
    link framework "Foundation"
    link framework "Metal"
    export *
}
EOF

rm -rf "$XCFRAMEWORK"
mkdir -p "$OUT_DIR"
xcodebuild -create-xcframework -library "$STAGE/libllama.a" -headers "$STAGE/Headers" -output "$XCFRAMEWORK" >/dev/null
cp "$LLAMA_SRC/LICENSE" "$OUT_DIR/LICENSE-llama.cpp"
cp "$WHISPER_SRC/LICENSE" "$OUT_DIR/LICENSE-whisper.cpp"
rm -f "$OUT_DIR"/.built-*
touch "$STAMP"
echo "==> Built $XCFRAMEWORK"
