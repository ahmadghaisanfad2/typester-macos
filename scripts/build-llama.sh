#!/bin/bash
# Builds llama.cpp as a static XCFramework for on-device dictation cleanup.
#
# Output: Vendor/llama/llama.xcframework (git-ignored). Package.swift links it
# into TypesterCore when it exists and defines TYPESTER_LLAMA; without it Alir
# still builds and the Cleanup feature says it is not part of this build.
#
# Why static and built here instead of llama.cpp's prebuilt XCFramework: that
# one is a dynamic framework, and a hardened-runtime app signed with the
# self-signed "Typester Developer" identity has no Team ID, so library
# validation refuses to load any embedded dylib ("mapping process and mapped
# file (non-platform) have different Team IDs"). Linking statically puts the
# code inside the signed executable.
#
# No BLAS backend: ggml-blas calls Accelerate's new cblas interface, which
# exists only from macOS 13.3, and Alir supports 13.0. Metal does the heavy
# lifting on Apple Silicon; Intel Macs use ggml's own CPU kernels.
#
# Pinned to one llama.cpp release; the tarball is verified before use. Re-runs
# are free once the stamp for this release exists.
set -euo pipefail

LLAMA_TAG="b13004"
LLAMA_SHA256="e9b39d076b6d5c44f2e2b712756ca7598a4fcca0babe2b6604c825b8474d2098"
MACOS_MIN="13.0"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
OUT_DIR="$PROJECT_DIR/Vendor/llama"
XCFRAMEWORK="$OUT_DIR/llama.xcframework"
STAMP="$OUT_DIR/.built-$LLAMA_TAG"
WORK="$PROJECT_DIR/.build/llama-$LLAMA_TAG"

if [[ -f "$STAMP" && -d "$XCFRAMEWORK" ]]; then
    echo "==> llama.cpp $LLAMA_TAG already built: $XCFRAMEWORK"
    exit 0
fi

command -v cmake >/dev/null 2>&1 || { echo "ERROR: cmake is required (brew install cmake)." >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "ERROR: Xcode is required." >&2; exit 1; }

mkdir -p "$WORK"
TARBALL="$WORK/llama.cpp-$LLAMA_TAG.tar.gz"
if [[ ! -f "$TARBALL" ]]; then
    echo "==> Downloading llama.cpp $LLAMA_TAG..."
    curl -fL --retry 3 -o "$TARBALL.part" "https://github.com/ggml-org/llama.cpp/archive/refs/tags/$LLAMA_TAG.tar.gz"
    mv "$TARBALL.part" "$TARBALL"
fi
ACTUAL_SHA="$(shasum -a 256 "$TARBALL" | awk '{print $1}')"
if [[ "$ACTUAL_SHA" != "$LLAMA_SHA256" ]]; then
    rm -f "$TARBALL"
    echo "ERROR: llama.cpp tarball checksum mismatch ($ACTUAL_SHA)." >&2
    exit 1
fi

SRC="$WORK/src"
rm -rf "$SRC"
mkdir -p "$SRC"
tar -xzf "$TARBALL" -C "$SRC" --strip-components 1

echo "==> Building llama.cpp $LLAMA_TAG (static, arm64 + x86_64, macOS $MACOS_MIN)..."
BUILD="$WORK/build"
rm -rf "$BUILD"
cmake -S "$SRC" -B "$BUILD" -G Xcode \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
    -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
    -DCMAKE_C_FLAGS="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument" \
    -DCMAKE_CXX_FLAGS="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument" \
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
    -DBUILD_SHARED_LIBS=OFF \
    -DLLAMA_BUILD_APP=OFF \
    -DLLAMA_BUILD_COMMON=OFF \
    -DLLAMA_BUILD_EXAMPLES=OFF \
    -DLLAMA_BUILD_TOOLS=OFF \
    -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_SERVER=OFF \
    -DLLAMA_BUILD_MTMD=OFF \
    -DLLAMA_OPENSSL=OFF \
    -DGGML_METAL=ON \
    -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_BLAS=OFF \
    -DGGML_NATIVE=OFF \
    -DGGML_OPENMP=OFF \
    >/dev/null
cmake --build "$BUILD" --config Release -j "$(sysctl -n hw.logicalcpu)" -- -quiet

echo "==> Packaging static XCFramework..."
STAGE="$WORK/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/Headers"
LIBS=()
while IFS= read -r lib; do LIBS+=("$lib"); done < <(find "$BUILD" -path '*/Release/lib*.a' -not -path '*Objects-normal*' | sort)
if [[ ${#LIBS[@]} -eq 0 ]]; then
    echo "ERROR: no static libraries were produced." >&2
    exit 1
fi
printf '    %s\n' "${LIBS[@]##*/}"
libtool -static -no_warning_for_no_symbols -o "$STAGE/libllama.a" "${LIBS[@]}"
lipo -info "$STAGE/libllama.a"

cp "$SRC/include/llama.h" "$STAGE/Headers/"
cp "$SRC"/ggml/include/*.h "$STAGE/Headers/"
cat > "$STAGE/Headers/module.modulemap" << 'EOF'
module llama {
    header "llama.h"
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
cp "$SRC/LICENSE" "$OUT_DIR/LICENSE-llama.cpp"
rm -f "$OUT_DIR"/.built-*
touch "$STAMP"
echo "==> Built $XCFRAMEWORK"
