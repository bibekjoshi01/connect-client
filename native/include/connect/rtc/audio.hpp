#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>

namespace connect_rtc {
inline constexpr std::size_t kFrameSamples = 160;
inline constexpr std::size_t kPacketBytes = 12 + kFrameSamples;
inline constexpr int kSampleRate = 8000;
using PcmFrame = std::array<std::int16_t, kFrameSamples>;
using VoicePacket = std::array<std::uint8_t, kPacketBytes>;
using Payload = std::array<std::uint8_t, kFrameSamples>;

class VoiceCodec {
 public:
  virtual ~VoiceCodec() = default;
  virtual void encode(const PcmFrame& pcm, Payload& encoded) const noexcept = 0;
  virtual void decode(const Payload& encoded, PcmFrame& pcm) const noexcept = 0;
};
// G.711 mu-law, RTP static payload type 0 (RFC 3551), implemented locally.
class PcmuCodec final : public VoiceCodec {
 public:
  static std::uint8_t encode_sample(std::int16_t sample) noexcept;
  static std::int16_t decode_sample(std::uint8_t sample) noexcept;
  void encode(const PcmFrame& pcm, Payload& encoded) const noexcept override;
  void decode(const Payload& encoded, PcmFrame& pcm) const noexcept override;
};
struct PacketFrame {
  std::uint16_t sequence{};
  std::uint32_t timestamp{}, ssrc{};
  Payload payload{};
};
class PacketFormat {
 public:
  virtual ~PacketFormat() = default;
  virtual VoicePacket encode(const PacketFrame& frame) const noexcept = 0;
  virtual bool decode(std::span<const std::uint8_t> packet, PacketFrame& frame) const noexcept = 0;
};
// Constrained RTP v2: mono PCMU, 20 ms, no CSRC/extensions/padding or RTCP.
class RtpPcmu final : public PacketFormat {
 public:
  VoicePacket encode(const PacketFrame& frame) const noexcept override;
  bool decode(std::span<const std::uint8_t> packet, PacketFrame& frame) const noexcept override;
};
class LossConcealer {
 public:
  virtual ~LossConcealer() = default;
  virtual void remember(const PcmFrame& pcm) noexcept = 0;
  virtual void missing(PcmFrame& pcm) noexcept = 0;
  virtual void reset() noexcept = 0;
};
// Repeat/decay for brief gaps, then silence. No recording or unbounded history.
class DecayConcealer final : public LossConcealer {
 public:
  void remember(const PcmFrame& pcm) noexcept override;
  void missing(PcmFrame& pcm) noexcept override;
  void reset() noexcept override;

 private:
  PcmFrame last_{};
  unsigned losses_{};
};
class PlayoutBuffer {
 public:
  virtual ~PlayoutBuffer() = default;
  virtual bool push(const PacketFrame& frame) noexcept = 0;
  virtual bool pull(PacketFrame& frame) noexcept = 0;
  virtual void reset() noexcept = 0;
};
// Sixteen slots; three-frame startup target. Playout clock comes from AudioTrack.
class JitterBuffer final : public PlayoutBuffer {
 public:
  bool push(const PacketFrame& frame) noexcept override;
  bool pull(PacketFrame& frame) noexcept override;
  void reset() noexcept override;

 private:
  struct Slot {
    bool full{};
    PacketFrame frame{};
  };
  std::array<Slot, 16> slots_{};
  bool initialized_{}, playing_{};
  unsigned buffered_{}, waited_{};
  std::uint16_t next_{};
  std::uint32_t timestamp_{}, ssrc_{};
};
// Android/JNI supplies serialization between capture, receive and playout threads.
class AudioPipeline {
 public:
  AudioPipeline(const VoiceCodec& codec, const PacketFormat& format, PlayoutBuffer& buffer,
                LossConcealer& conceal, std::uint32_t ssrc, std::uint16_t sequence = 0,
                std::uint32_t timestamp = 0) noexcept;
  VoicePacket capture(const PcmFrame& frame, bool muted = false) noexcept;
  bool receive(std::span<const std::uint8_t> packet) noexcept;
  bool playout(PcmFrame& frame) noexcept;

 private:
  const VoiceCodec& codec_;
  const PacketFormat& format_;
  PlayoutBuffer& buffer_;
  LossConcealer& conceal_;
  PacketFrame outbound_{};
  bool received_{};
};
}  // namespace connect_rtc
