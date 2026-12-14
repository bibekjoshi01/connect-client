#include <jni.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <unordered_map>

#include "connect/rtc/opus_audio.hpp"

namespace {
using namespace connect_rtc;
struct SpeechFrame {
  OpusDecodedFrame audio;
  jlong sequence{};
};

// Separate from the codec lock. Contention can drop analysis audio only.
class SpeechAudioQueue {
 public:
  jlong set_enabled(bool enabled) {
    std::lock_guard lock(mu_);
    auto current = generation();
    if ((current % 2 != 0) != enabled) {
      current += 1;
      generation_.store(current, std::memory_order_relaxed);
      frames_.fill({});
      head_ = size_ = 0;
    }
    return current;
  }

  jlong generation() const { return generation_.load(std::memory_order_relaxed); }

  void offer(jlong expected, const SpeechFrame& frame) {
    std::unique_lock lock(mu_, std::try_to_lock);
    if (!lock || generation() != expected) return;
    if (size_ == frames_.size()) {
      head_ = (head_ + 1) % frames_.size();
      --size_;
    }
    frames_[(head_ + size_) % frames_.size()] = frame;
    ++size_;
  }

  bool read(jlong expected, SpeechFrame& frame) {
    std::lock_guard lock(mu_);
    if (expected % 2 == 0 || generation() != expected || size_ == 0) return false;
    frame = frames_[head_];
    frames_[head_] = {};
    head_ = (head_ + 1) % frames_.size();
    --size_;
    return true;
  }

 private:
  std::mutex mu_;
  std::atomic<jlong> generation_{0};
  std::array<SpeechFrame, 32> frames_{};
  std::size_t head_{}, size_{};
};

struct Engine {
  std::mutex mu;
  OpusPipeline pipeline;
  SpeechAudioQueue speech;
  jlong playout_sequence{};
  Engine(std::uint32_t ssrc, std::uint16_t seq, std::uint32_t stamp, OpusProfile profile)
      : pipeline(ssrc, seq, stamp, profile) {}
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
extern "C" JNIEXPORT jlong JNICALL Java_dev_connect_connect_1mobile_NativeVoice_createPipeline(
    JNIEnv*, jclass, jlong ssrc, jint seq, jlong stamp, jint profile) {
  if (ssrc <= 0 || ssrc > 0xffffffffLL || seq < 0 || seq > 65535 || stamp < 0 ||
      stamp > 0xffffffffLL || profile < 0 || profile > 2)
    return 0;
  std::lock_guard lock(registry_mutex);
  if (engines.size() >= 2 || next_handle == INT64_MAX) return 0;
  const auto handle = next_handle++;
  try {
    engines.emplace(handle,
                    std::make_shared<Engine>(ssrc, seq, stamp, static_cast<OpusProfile>(profile)));
  } catch (...) {
    return 0;
  }
  return handle;
}
extern "C" JNIEXPORT jbyteArray JNICALL Java_dev_connect_connect_1mobile_NativeVoice_capture(
    JNIEnv* env, jclass, jlong handle, jshortArray samples, jboolean muted) {
  const auto engine = lookup(handle);
  if (!engine || samples == nullptr || env->GetArrayLength(samples) != kOpusSamples) return nullptr;
  OpusPcm pcm{};
  env->GetShortArrayRegion(samples, 0, kOpusSamples, pcm.data());
  if (env->ExceptionCheck()) return nullptr;
  OpusPacket packet{};
  jsize size;
  {
    std::lock_guard lock(engine->mu);
    size = static_cast<jsize>(engine->pipeline.capture(pcm, muted, packet));
  }
  if (!size) return nullptr;
  auto result = env->NewByteArray(size);
  if (result != nullptr)
    env->SetByteArrayRegion(result, 0, size, reinterpret_cast<const jbyte*>(packet.data()));
  return result;
}
extern "C" JNIEXPORT jboolean JNICALL Java_dev_connect_connect_1mobile_NativeVoice_receiveAt(
    JNIEnv* env, jclass, jlong handle, jbyteArray bytes, jlong arrival) {
  const auto engine = lookup(handle);
  if (!engine || bytes == nullptr) return false;
  const auto size = env->GetArrayLength(bytes);
  if (size <= 12 || size > static_cast<jsize>(kOpusPacket)) return false;
  OpusPacket packet{};
  env->GetByteArrayRegion(bytes, 0, size, reinterpret_cast<jbyte*>(packet.data()));
  if (env->ExceptionCheck()) return false;
  std::lock_guard lock(engine->mu);
  return engine->pipeline.receive(std::span(packet).first(size),
                                  arrival > 0 ? static_cast<uint64_t>(arrival) : 0);
}
extern "C" JNIEXPORT jshortArray JNICALL
Java_dev_connect_connect_1mobile_NativeVoice_playout(JNIEnv* env, jclass, jlong handle) {
  const auto engine = lookup(handle);
  if (!engine) return nullptr;
  OpusPlayout pcm{};
  SpeechFrame speech{};
  const auto generation = engine->speech.generation();
  const bool analyze = generation % 2 != 0;
  jsize size;
  {
    std::lock_guard lock(engine->mu);
    speech.sequence = ++engine->playout_sequence;
    size = static_cast<jsize>(engine->pipeline.render(pcm, analyze ? &speech.audio : nullptr));
  }
  if (analyze) engine->speech.offer(generation, speech);
  auto result = env->NewShortArray(size);
  if (result != nullptr) env->SetShortArrayRegion(result, 0, size, pcm.data());
  return result;
}
extern "C" JNIEXPORT jlong JNICALL Java_dev_connect_connect_1mobile_NativeVoice_setSpeechAnalysis(
    JNIEnv*, jclass, jlong handle, jboolean enabled) {
  const auto engine = lookup(handle);
  return engine ? engine->speech.set_enabled(enabled) : 0;
}

extern "C" JNIEXPORT jboolean JNICALL Java_dev_connect_connect_1mobile_NativeVoice_readSpeechFrame(
    JNIEnv* env, jclass, jlong handle, jlong generation, jshortArray pcm, jlongArray metadata) {
  const auto engine = lookup(handle);
  if (!engine || !pcm || !metadata || env->GetArrayLength(pcm) != kOpusSamples ||
      env->GetArrayLength(metadata) != 2)
    return false;
  SpeechFrame frame{};
  if (!engine->speech.read(generation, frame)) return false;
  env->SetShortArrayRegion(pcm, 0, kOpusSamples, frame.audio.pcm.data());
  const jlong fields[]{frame.sequence, static_cast<jlong>(frame.audio.kind)};
  env->SetLongArrayRegion(metadata, 0, 2, fields);
  return !env->ExceptionCheck();
}
extern "C" JNIEXPORT jint JNICALL
Java_dev_connect_connect_1mobile_NativeVoice_takeFeedback(JNIEnv*, jclass, jlong handle) {
  const auto engine = lookup(handle);
  if (!engine) return -1;
  std::lock_guard lock(engine->mu);
  return engine->pipeline.take_feedback();
}
extern "C" JNIEXPORT jboolean JNICALL Java_dev_connect_connect_1mobile_NativeVoice_applyFeedback(
    JNIEnv*, jclass, jlong handle, jint missing_frames, jint jitter, jint rtt) {
  const auto engine = lookup(handle);
  if (!engine || missing_frames < 0 || jitter < 0) return false;
  std::lock_guard lock(engine->mu);
  return engine->pipeline.apply_feedback(static_cast<unsigned>(missing_frames),
                                         static_cast<unsigned>(jitter), rtt);
}
extern "C" JNIEXPORT void JNICALL
Java_dev_connect_connect_1mobile_NativeVoice_resetNetworkEstimate(JNIEnv*, jclass, jlong handle) {
  const auto engine = lookup(handle);
  if (!engine) return;
  std::lock_guard lock(engine->mu);
  engine->pipeline.reset_network_estimate();
}
extern "C" JNIEXPORT jintArray JNICALL
Java_dev_connect_connect_1mobile_NativeVoice_quality(JNIEnv* env, jclass, jlong handle) {
  const auto engine = lookup(handle);
  if (!engine) return nullptr;
  OpusQuality stats;
  {
    std::lock_guard lock(engine->mu);
    stats = engine->pipeline.quality();
  }
  const jint values[] = {static_cast<jint>(stats.frames), static_cast<jint>(stats.missing),
                         static_cast<jint>(stats.jitter_ms), static_cast<jint>(stats.buffer_ms),
                         static_cast<jint>(stats.concealed)};
  const auto result = env->NewIntArray(5);
  if (result) env->SetIntArrayRegion(result, 0, 5, values);
  return result;
}
extern "C" JNIEXPORT void JNICALL Java_dev_connect_connect_1mobile_NativeVoice_close(JNIEnv*,
                                                                                     jclass,
                                                                                     jlong handle) {
  std::lock_guard lock(registry_mutex);
  engines.erase(
      handle);  // In-flight calls retain shared ownership; never dereference a raw handle.
}
