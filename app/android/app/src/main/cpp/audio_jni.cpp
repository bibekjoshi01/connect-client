#include <jni.h>

#include <memory>
#include <mutex>
#include <unordered_map>

#include "connect/rtc/audio.hpp"

namespace {
using namespace connect_rtc;
struct Engine {
  std::mutex mu;
  PcmuCodec codec;
  RtpPcmu packets;
  JitterBuffer buffer;
  DecayConcealer loss;
  AudioPipeline pipeline;
  Engine(std::uint32_t ssrc, std::uint16_t seq, std::uint32_t stamp)
      : pipeline(codec, packets, buffer, loss, ssrc, seq, stamp) {}
};
std::mutex registry_mutex;
std::unordered_map<jlong, std::shared_ptr<Engine>> engines;
jlong next_handle = 1;
std::shared_ptr<Engine> lookup(jlong handle) {
  std::lock_guard lock(registry_mutex);
  const auto it = engines.find(handle);
  return it == engines.end() ? nullptr : it->second;
}
}  // namespace
extern "C" JNIEXPORT jlong JNICALL Java_dev_connect_connect_1mobile_NativeVoice_create(
    JNIEnv*, jclass, jlong ssrc, jint seq, jlong stamp) {
  if (ssrc <= 0 || ssrc > 0xffffffffLL || seq < 0 || seq > 65535 || stamp < 0 ||
      stamp > 0xffffffffLL)
    return 0;
  std::lock_guard lock(registry_mutex);
  if (engines.size() >= 2 || next_handle == INT64_MAX) return 0;
  const auto handle = next_handle++;
  engines.emplace(handle, std::make_shared<Engine>(ssrc, seq, stamp));
  return handle;
}
extern "C" JNIEXPORT jbyteArray JNICALL Java_dev_connect_connect_1mobile_NativeVoice_capture(
    JNIEnv* env, jclass, jlong handle, jshortArray samples, jboolean muted) {
  const auto engine = lookup(handle);
  if (!engine || samples == nullptr || env->GetArrayLength(samples) != kFrameSamples)
    return nullptr;
  PcmFrame pcm{};
  env->GetShortArrayRegion(samples, 0, kFrameSamples, pcm.data());
  if (env->ExceptionCheck()) return nullptr;
  VoicePacket packet{};
  {
    std::lock_guard lock(engine->mu);
    packet = engine->pipeline.capture(pcm, muted);
  }
  auto result = env->NewByteArray(kPacketBytes);
  if (result != nullptr)
    env->SetByteArrayRegion(result, 0, kPacketBytes, reinterpret_cast<const jbyte*>(packet.data()));
  return result;
}
extern "C" JNIEXPORT jboolean JNICALL Java_dev_connect_connect_1mobile_NativeVoice_receive(
    JNIEnv* env, jclass, jlong handle, jbyteArray bytes) {
  const auto engine = lookup(handle);
  if (!engine || bytes == nullptr || env->GetArrayLength(bytes) != kPacketBytes) return false;
  VoicePacket packet{};
  env->GetByteArrayRegion(bytes, 0, kPacketBytes, reinterpret_cast<jbyte*>(packet.data()));
  if (env->ExceptionCheck()) return false;
  std::lock_guard lock(engine->mu);
  return engine->pipeline.receive(packet);
}
extern "C" JNIEXPORT jshortArray JNICALL
Java_dev_connect_connect_1mobile_NativeVoice_playout(JNIEnv* env, jclass, jlong handle) {
  const auto engine = lookup(handle);
  if (!engine) return nullptr;
  PcmFrame pcm{};
  {
    std::lock_guard lock(engine->mu);
    engine->pipeline.playout(pcm);
  }
  auto result = env->NewShortArray(kFrameSamples);
  if (result != nullptr) env->SetShortArrayRegion(result, 0, kFrameSamples, pcm.data());
  return result;
}
extern "C" JNIEXPORT void JNICALL Java_dev_connect_connect_1mobile_NativeVoice_close(JNIEnv*,
                                                                                     jclass,
                                                                                     jlong handle) {
  std::lock_guard lock(registry_mutex);
  engines.erase(
      handle);  // In-flight calls retain shared ownership; never dereference a raw handle.
}
