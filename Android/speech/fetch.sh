#!/bin/bash
# Fetches the speech engines Baruch is built with, at fixed versions, into third_party/ (not in git).
set -euo pipefail
cd "$(dirname "$0")/../third_party"
[ -d whisper.cpp ] || git clone -q --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp.git
# A tag can be moved, a commit can't.
[ "$(git -C whisper.cpp rev-parse HEAD)" = 96ec4d9823e9d0211944172da35f9f29134af990 ] || { echo "whisper.cpp isn't the expected version" >&2; exit 1; }
if [ ! -d sherpa-onnx ]; then
    # Its library for Android, and the headers, which only come with another package.
    base=https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4
    mkdir -p sherpa.part/lib sherpa.part/headers
    curl -sSfL "$base/sherpa-onnx-2.0.4.aar" -o sherpa.part/library.aar
    echo "1a0408dd0b315e20c2f7a340476c56e5581e923f44e0dc38e9f7750640905efc  sherpa.part/library.aar" | shasum -a 256 -c -
    unzip -qoj sherpa.part/library.aar 'jni/arm64-v8a/libonnxruntime.so' 'jni/arm64-v8a/libsherpa-onnx-c-api.so' -d sherpa.part/lib
    curl -sSfL "$base/sherpa-onnx-v2.0.4-android-aarch64-termux-shared.tar.bz2" -o sherpa.part/headers.tar.bz2
    echo "3f4332795bed6fccc0984fc19f715bf6858f0155d285148aa6a3158d6a0a6c31  sherpa.part/headers.tar.bz2" | shasum -a 256 -c -
    tar xjf sherpa.part/headers.tar.bz2 -C sherpa.part/headers --strip-components 1
    mv sherpa.part/headers/include sherpa.part/include
    rm -r sherpa.part/headers sherpa.part/headers.tar.bz2 sherpa.part/library.aar
    mv sherpa.part sherpa-onnx
fi
