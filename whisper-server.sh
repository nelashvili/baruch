#!/bin/bash
# Builds .build/whisper/whisper-server, which runs the Hebrew model: whisper.cpp at a fixed version, with everything it needs
# inside, so it works on a Mac without Homebrew. build.sh runs this. Needs cmake. Does nothing when it is already built.
set -euo pipefail
cd "$(dirname "$0")"
# The version and commit that Android/speech/fetch.sh has too.
version=v1.9.6 commit=96ec4d9823e9d0211944172da35f9f29134af990
folder=.build/whisper source=.build/whisper/source
settings=(
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0
    -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON
    -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.4-a+dotprod+fp16  # what an M1 has
    -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_BUILD_SERVER=ON -DWHISPER_SDL2=OFF
)
stamp="$commit ${settings[*]}"
[ "$(cat "$folder/stamp" 2>/dev/null)" != "$stamp" ] || [ ! -x "$folder/whisper-server" ] || exit 0
command -v cmake >/dev/null || { echo "Building Baruch needs cmake: brew install cmake" >&2; exit 1; }
rm -rf "$folder"
mkdir -p "$folder"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" https://github.com/ggml-org/whisper.cpp.git "$source"
# A tag can be moved, a commit can't.
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ] || { echo "whisper.cpp isn't the expected version" >&2; exit 1; }
cmake -S "$source" -B "$folder/work" "${settings[@]}" >/dev/null
cmake --build "$folder/work" --target whisper-server -j >/dev/null
cp "$folder/work/bin/whisper-server" "$source/LICENSE" "$folder/"
# Anything outside macOS itself would be missing on another Mac.
if otool -L "$folder/whisper-server" | tail -n +2 | grep -vE '^\s*(/usr/lib/|/System/)'; then echo "whisper-server needs the libraries above" >&2; exit 1; fi
rm -rf "$folder/work" "$source"
echo "$stamp" > "$folder/stamp"
