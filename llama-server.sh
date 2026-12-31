#!/bin/bash
# Builds .build/llama/llama-server, which runs the model that writes the notes of private calls: llama.cpp at a fixed version, with
# everything it needs inside, so it works on a Mac without Homebrew. It is built without its web page, HTTPS and other programs, so it
# can't download anything. build.sh runs this. Needs cmake. Does nothing when it is already built.
set -euo pipefail
cd "$(dirname "$0")"
version=b13368 commit=7b923e60af99239b876f33c192b736623ab573cf
folder=.build/llama source=.build/llama/source
settings=(
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0
    -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON
    -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.4-a+dotprod+fp16  # what an M1 has
    -DGGML_OPENMP=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_TOOLS=ON -DLLAMA_BUILD_SERVER=ON
    -DLLAMA_BUILD_UI=OFF -DLLAMA_USE_PREBUILT_UI=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_SUBPROCESS=OFF
)
stamp="$commit ${settings[*]}"
[ "$(cat "$folder/stamp" 2>/dev/null)" != "$stamp" ] || [ ! -x "$folder/llama-server" ] || exit 0
command -v cmake >/dev/null || { echo "Building Baruch needs cmake: brew install cmake" >&2; exit 1; }
rm -rf "$folder"
mkdir -p "$folder"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" https://github.com/ggml-org/llama.cpp.git "$source"
# A tag can be moved, a commit can't.
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ] || { echo "llama.cpp isn't the expected version" >&2; exit 1; }
cmake -S "$source" -B "$folder/work" "${settings[@]}" >/dev/null
cmake --build "$folder/work" --target llama-server -j >/dev/null
cp "$folder/work/bin/llama-server" "$source/LICENSE" "$folder/"
cat "$source"/licenses/* > "$folder/LICENSES-more"
# Anything outside macOS itself would be missing on another Mac.
if otool -L "$folder/llama-server" | tail -n +2 | grep -vE '^\s*(/usr/lib/|/System/)'; then echo "llama-server needs the libraries above" >&2; exit 1; fi
rm -rf "$folder/work" "$source"
echo "$stamp" > "$folder/stamp"
