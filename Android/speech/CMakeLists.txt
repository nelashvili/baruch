cmake_minimum_required(VERSION 3.22)
project(baruch_speech CXX C)
set(CMAKE_CXX_STANDARD 17)
set(THIRD ${CMAKE_CURRENT_SOURCE_DIR}/../third_party)

set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)  # lets the settings below reach Whisper
set(BUILD_SHARED_LIBS OFF)
set(WHISPER_BUILD_TESTS OFF)
set(WHISPER_BUILD_EXAMPLES OFF)
set(WHISPER_BUILD_SERVER OFF)
set(GGML_OPENMP OFF)
set(GGML_NATIVE OFF)
# Twice as fast as plain arm64. Needs a processor from about 2021 or later.
set(GGML_CPU_ARM_ARCH armv8.6-a+dotprod+i8mm+fp16)
add_subdirectory(${THIRD}/whisper.cpp whisper EXCLUDE_FROM_ALL)

add_library(sherpa SHARED IMPORTED)
set_target_properties(sherpa PROPERTIES IMPORTED_LOCATION ${THIRD}/sherpa-onnx/lib/libsherpa-onnx-c-api.so
    INTERFACE_INCLUDE_DIRECTORIES ${THIRD}/sherpa-onnx/include)

# Only sherpa uses it, but a library must be linked here to be packed into the app.
add_library(onnxruntime SHARED IMPORTED)
set_target_properties(onnxruntime PROPERTIES IMPORTED_LOCATION ${THIRD}/sherpa-onnx/lib/libonnxruntime.so)

set(EXAMPLES ${THIRD}/whisper.cpp/examples)
add_library(baruch-speech SHARED speech.cpp ${EXAMPLES}/quantize/quantize.cpp ${EXAMPLES}/common-ggml.cpp ${EXAMPLES}/common.cpp)
target_include_directories(baruch-speech PRIVATE ${EXAMPLES})
set_source_files_properties(${EXAMPLES}/quantize/quantize.cpp PROPERTIES COMPILE_DEFINITIONS main=quantize_main)
target_link_libraries(baruch-speech PRIVATE whisper sherpa onnxruntime log)
target_link_options(baruch-speech PRIVATE -Wl,-z,max-page-size=16384 -Wl,--exclude-libs,ALL)

# The Blood core, and what calls it. Gradle builds the core first (core/build.sh android). The way back has its own.
if(NOT CALLS_IN_SWIFT)
    set(CORE ${CMAKE_CURRENT_SOURCE_DIR}/../../core/build/android)
    add_library(core SHARED IMPORTED)
    set_target_properties(core PROPERTIES IMPORTED_LOCATION ${CORE}/libbaruch_core.so INTERFACE_INCLUDE_DIRECTORIES ${CORE})
    add_library(baruch-phone SHARED ../core/phone.c)
    target_compile_options(baruch-phone PRIVATE -Wall -Wextra -Werror)
    target_link_libraries(baruch-phone PRIVATE core)
    target_link_options(baruch-phone PRIVATE -Wl,-z,max-page-size=16384)
endif()
