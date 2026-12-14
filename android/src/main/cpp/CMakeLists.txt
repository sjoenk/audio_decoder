cmake_minimum_required(VERSION 3.22.1)
project(audio_decoder_native C)

add_library(audio_decoder_native SHARED native_mp3.c pcm_converter.c)

target_include_directories(audio_decoder_native PRIVATE third_party)
target_compile_options(audio_decoder_native PRIVATE
    -O2
    -Wall
    # Keep float rounding the same on every ABI and compiler version, so the
    # decoded PCM does not change between builds.
    -ffp-contract=off
)
# 16 KB page alignment, required for apps targeting Android 15+ on Google Play.
target_link_options(audio_decoder_native PRIVATE "-Wl,-z,max-page-size=16384")
target_link_libraries(audio_decoder_native PRIVATE log m)
