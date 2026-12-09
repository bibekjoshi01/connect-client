#pragma once

#include <array>
#include <cstdint>
#include <span>

struct OpusEncoder;
struct OpusDecoder;

namespace connect_rtc {
// Fixed-rate full-band speech. Endpoint TLS provides encryption, not the codec.
inline constexpr int kOpusRate = 48000;
inline constexpr std::size_t kOpusSamples = 960;
inline constexpr std::size_t kOpusPayload = 80;  // 32 kbit/s, 20 ms, no DTX.
inline constexpr std::size_t kOpusPacket = 12 + kOpusPayload;
using OpusPcm = std::array<std::int16_t, kOpusSamples>;
using OpusPayload = std::array<std::uint8_t, kOpusPayload>;
using OpusPacket = std::array<std::uint8_t, kOpusPacket>;

// Keep the codec independent of packetization, playout policy and device I/O.
class OpusCodec {
 public:
  OpusCodec();
  ~OpusCodec();
  OpusCodec(const OpusCodec&) = delete;
  OpusCodec& operator=(const OpusCodec&) = delete;
  bool encode(const OpusPcm& pcm, bool muted, OpusPayload& payload) noexcept;
  bool decode(const OpusPayload& payload, OpusPcm& pcm) noexcept;
  bool conceal(OpusPcm& pcm) noexcept;

 private:
  OpusEncoder* encoder_{};
  OpusDecoder* decoder_{};
};

struct OpusFrame {
  std::uint16_t sequence{};
  std::uint32_t timestamp{}, ssrc{};
  OpusPayload payload{};
};
class RtpOpus {
 public:
  OpusPacket encode(const OpusFrame& frame) const noexcept;
  bool decode(std::span<const std::uint8_t> packet, OpusFrame& frame) const noexcept;
};

enum class PlayoutResult { waiting, packet, missing };
class OpusJitterBuffer {
 public:
  bool push(const OpusFrame& frame) noexcept;
  PlayoutResult pull(OpusFrame& frame) noexcept;

 private:
  struct Slot {
    bool full{};
    OpusFrame frame{};
  };
  std::array<Slot, 16> slots_{};
  std::uint32_t remote_ssrc_{}, remote_timestamp_{};
  std::uint16_t next_{}, remote_sequence_{};
  bool initialized_{}, playing_{};
  unsigned buffered_{}, waited_{}, missed_{};
};

// Android/JNI serializes access; this facade owns no sockets or platform state.
class OpusPipeline {
 public:
  OpusPipeline(std::uint32_t ssrc, std::uint16_t sequence, std::uint32_t timestamp);
  bool capture(const OpusPcm& pcm, bool muted, OpusPacket& packet) noexcept;
  bool receive(std::span<const std::uint8_t> packet) noexcept;
  bool playout(OpusPcm& pcm) noexcept;

 private:
  OpusCodec codec_;
  RtpOpus format_;
  OpusJitterBuffer buffer_;
  OpusFrame outbound_{};
  unsigned losses_{};
};
}  // namespace connect_rtc
