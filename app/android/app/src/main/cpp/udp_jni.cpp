#include <jni.h>

#include <array>

#include "libconnect_udp.h"

namespace {
constexpr int max_description = 4096;
constexpr int max_packet = 112;

jbyteArray result(JNIEnv* env, const char* data, int size) {
  if (size <= 0) return nullptr;
  auto bytes = env->NewByteArray(size);
  if (bytes) env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<const jbyte*>(data));
  return bytes;
}
}  // namespace

extern "C" JNIEXPORT jlong JNICALL Java_dev_connect_connect_1mobile_NativeUdp_create(
    JNIEnv* env, jclass, jboolean caller, jlong ssrc, jbyteArray config) {
  if (ssrc <= 0 || ssrc > UINT32_MAX || !config) return 0;
  std::array<char, 1024> data{};
  const auto size = env->GetArrayLength(config);
  if (size > static_cast<jsize>(data.size())) return 0;
  env->GetByteArrayRegion(config, 0, size, reinterpret_cast<jbyte*>(data.data()));
  if (env->ExceptionCheck()) return 0;
  return connect_udp_create(caller, static_cast<uint32_t>(ssrc), data.data(), size);
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_dev_connect_connect_1mobile_NativeUdp_description(JNIEnv* env, jclass, jlong handle) {
  std::array<char, max_description> data{};
  const auto size = connect_udp_description(handle, data.data(), max_description);
  return result(env, data.data(), size);
}

extern "C" JNIEXPORT jboolean JNICALL Java_dev_connect_connect_1mobile_NativeUdp_connect(
    JNIEnv* env, jclass, jlong handle, jbyteArray description) {
  if (!description) return false;
  const auto size = env->GetArrayLength(description);
  if (size <= 0 || size > max_description) return false;
  std::array<char, max_description> data{};
  env->GetByteArrayRegion(description, 0, size, reinterpret_cast<jbyte*>(data.data()));
  if (env->ExceptionCheck()) return false;
  return connect_udp_connect(handle, data.data(), size) == 1;
}

extern "C" JNIEXPORT jboolean JNICALL Java_dev_connect_connect_1mobile_NativeUdp_write(
    JNIEnv* env, jclass, jlong handle, jbyteArray packet) {
  if (!packet) return false;
  const auto size = env->GetArrayLength(packet);
  if (size < 52 || size > max_packet) return false;
  std::array<char, max_packet> data{};
  env->GetByteArrayRegion(packet, 0, size, reinterpret_cast<jbyte*>(data.data()));
  if (env->ExceptionCheck()) return false;
  return connect_udp_write(handle, data.data(), size) == 1;
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_dev_connect_connect_1mobile_NativeUdp_read(JNIEnv* env, jclass, jlong handle) {
  std::array<char, max_packet> data{};
  const auto size = connect_udp_read(handle, data.data(), max_packet);
  return result(env, data.data(), size);
}

extern "C" JNIEXPORT jint JNICALL Java_dev_connect_connect_1mobile_NativeUdp_rtt(JNIEnv*, jclass,
                                                                                 jlong handle) {
  return connect_udp_rtt(handle);
}

extern "C" JNIEXPORT jboolean JNICALL
Java_dev_connect_connect_1mobile_NativeUdp_relay(JNIEnv*, jclass, jlong handle) {
  return connect_udp_relay(handle) == 1;
}

extern "C" JNIEXPORT void JNICALL Java_dev_connect_connect_1mobile_NativeUdp_close(JNIEnv*, jclass,
                                                                                   jlong handle) {
  connect_udp_close(handle);
}
