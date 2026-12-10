cmake_minimum_required(VERSION 3.22)
project(connect_android_audio LANGUAGES C CXX)
set(BUILD_TESTING OFF CACHE BOOL "Host tests run separately" FORCE)
add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/../../../native" "${CMAKE_CURRENT_BINARY_DIR}/connect-native")
add_library(connect_audio SHARED src/main/cpp/audio_jni.cpp)
target_link_libraries(connect_audio PRIVATE connect_rtc)
target_compile_features(connect_audio PRIVATE cxx_std_20)
target_compile_options(connect_audio PRIVATE -Wall -Wextra -Werror)

find_program(CONNECT_GO go REQUIRED)
if(ANDROID_ABI STREQUAL "arm64-v8a")
  set(CONNECT_GOARCH arm64)
elseif(ANDROID_ABI STREQUAL "armeabi-v7a")
  set(CONNECT_GOARCH arm)
elseif(ANDROID_ABI STREQUAL "x86_64")
  set(CONNECT_GOARCH amd64)
elseif(ANDROID_ABI STREQUAL "x86")
  set(CONNECT_GOARCH 386)
else()
  message(FATAL_ERROR "Unsupported UDP library ABI: ${ANDROID_ABI}")
endif()

# The codec stays C++ and the separately built Pion module owns UDP I/O and crypto.
set(CONNECT_UDP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../native/udp")
set(CONNECT_UDP_SO "${CMAKE_CURRENT_BINARY_DIR}/libconnect_udp.so")
set(CONNECT_UDP_HEADER "${CMAKE_CURRENT_BINARY_DIR}/libconnect_udp.h")
file(GLOB_RECURSE CONNECT_UDP_SOURCES CONFIGURE_DEPENDS "${CONNECT_UDP_DIR}/*.go")
add_custom_command(OUTPUT "${CONNECT_UDP_SO}" "${CONNECT_UDP_HEADER}"
  COMMAND "${CMAKE_COMMAND}" -E env
    GOOS=android GOARCH=${CONNECT_GOARCH} GOARM=7 CGO_ENABLED=1
    "CC=\"${CMAKE_C_COMPILER}\" --target=${CMAKE_C_COMPILER_TARGET}"
    "${CONNECT_GO}" build -mod=readonly -trimpath -buildmode=c-shared
    "-ldflags=-s -w -extldflags=-Wl,-z,max-page-size=16384"
    -o "${CONNECT_UDP_SO}" .
  DEPENDS ${CONNECT_UDP_SOURCES} "${CONNECT_UDP_DIR}/go.mod" "${CONNECT_UDP_DIR}/go.sum" "${CONNECT_UDP_DIR}/androidnet/go.mod"
  WORKING_DIRECTORY "${CONNECT_UDP_DIR}"
  VERBATIM)
add_custom_target(connect_udp_build DEPENDS "${CONNECT_UDP_SO}" "${CONNECT_UDP_HEADER}")
add_library(connect_udp SHARED IMPORTED)
set_target_properties(connect_udp PROPERTIES IMPORTED_LOCATION "${CONNECT_UDP_SO}")
add_dependencies(connect_audio connect_udp_build)
target_sources(connect_audio PRIVATE src/main/cpp/udp_jni.cpp)
target_include_directories(connect_audio PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
target_link_libraries(connect_audio PRIVATE connect_udp)
