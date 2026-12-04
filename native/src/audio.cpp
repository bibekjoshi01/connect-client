#include "connect/rtc/audio.hpp"

#include <algorithm>

namespace connect_rtc {
namespace {
int distance(std::uint16_t seq, std::uint16_t base) noexcept {
  const auto delta = static_cast<std::uint16_t>(seq - base);
  return delta < 32768 ? static_cast<int>(delta) : static_cast<int>(delta) - 65536;
}
void put32(std::uint8_t* out, std::uint32_t value) noexcept {
  for (int i = 0; i < 4; ++i) out[i] = static_cast<std::uint8_t>(value >> (24 - i * 8));
}
std::uint32_t get32(const std::uint8_t* in) noexcept {
  std::uint32_t value = 0;
  for (int i = 0; i < 4; ++i) value = (value << 8) | in[i];
  return value;
}
}  // namespace
std::uint8_t PcmuCodec::encode_sample(std::int16_t sample) noexcept {
  const int value = sample;
  int magnitude = value < 0 ? (-value + 3) / 4 : value / 4;
  magnitude = std::min(magnitude, 8158) + 33;
  unsigned segment = 0;
  while (segment < 7 && magnitude > ((64 << segment) - 1)) ++segment;
  const auto quantized = (segment << 4) | ((magnitude >> (segment + 1)) & 15);
  return static_cast<std::uint8_t>(quantized ^ (value < 0 ? 0x7f : 0xff));
}
std::int16_t PcmuCodec::decode_sample(std::uint8_t sample) noexcept {
  const unsigned value = static_cast<std::uint8_t>(~sample);
  const int magnitude = static_cast<int>(((value & 15) * 8 + 132) << ((value >> 4) & 7));
  return static_cast<std::int16_t>((value & 128) ? 132 - magnitude : magnitude - 132);
}
void PcmuCodec::encode(const PcmFrame& pcm, Payload& encoded) const noexcept {
  for (std::size_t i = 0; i < pcm.size(); ++i) encoded[i] = encode_sample(pcm[i]);
}
void PcmuCodec::decode(const Payload& encoded, PcmFrame& pcm) const noexcept {
  for (std::size_t i = 0; i < pcm.size(); ++i) pcm[i] = decode_sample(encoded[i]);
}
VoicePacket RtpPcmu::encode(const PacketFrame& frame) const noexcept {
  VoicePacket out{};
  out[0] = 0x80;
  out[2] = static_cast<std::uint8_t>(frame.sequence >> 8);
  out[3] = static_cast<std::uint8_t>(frame.sequence);
  put32(out.data() + 4, frame.timestamp);
  put32(out.data() + 8, frame.ssrc);
  std::copy(frame.payload.begin(), frame.payload.end(), out.begin() + 12);
  return out;
}
bool RtpPcmu::decode(std::span<const std::uint8_t> packet, PacketFrame& frame) const noexcept {
  if (packet.size() != kPacketBytes || packet[0] != 0x80 || (packet[1] & 0x7f) != 0) return false;
  frame.sequence = static_cast<std::uint16_t>((packet[2] << 8) | packet[3]);
  frame.timestamp = get32(packet.data() + 4);
  frame.ssrc = get32(packet.data() + 8);
  if (frame.ssrc == 0) return false;
  std::copy(packet.begin() + 12, packet.end(), frame.payload.begin());
  return true;
}
void DecayConcealer::remember(const PcmFrame& pcm) noexcept {
  last_ = pcm;
  losses_ = 0;
}
void DecayConcealer::missing(PcmFrame& pcm) noexcept {
  if (losses_ < 6) {
    ++losses_;
    for (auto& sample : last_) sample = static_cast<std::int16_t>(sample * 3 / 4);
  } else {
    last_.fill(0);
  }
  pcm = last_;
}
void DecayConcealer::reset() noexcept {
  last_.fill(0);
  losses_ = 0;
}
void JitterBuffer::reset() noexcept {
  slots_ = {};
  initialized_ = playing_ = false;
  buffered_ = waited_ = 0;
  next_ = 0;
  timestamp_ = ssrc_ = 0;
}
bool JitterBuffer::push(const PacketFrame& frame) noexcept {
  if (frame.ssrc == 0) return false;
  if (initialized_ && frame.ssrc != ssrc_) return false;
  if (!initialized_) {
    initialized_ = true;
    next_ = frame.sequence;
    timestamp_ = frame.timestamp;
    ssrc_ = frame.ssrc;
  }
  int delta = distance(frame.sequence, next_);
  if (delta < 0 && (playing_ || delta <= -static_cast<int>(slots_.size()))) return false;
  const auto expected =
      timestamp_ + static_cast<std::uint32_t>(delta * static_cast<int>(kFrameSamples));
  if (frame.timestamp != expected) return false;
  if (delta >= static_cast<int>(slots_.size())) {
    // Discard obsolete buffered audio after a stall rather than growing delay.
    reset();
    initialized_ = true;
    next_ = frame.sequence;
    timestamp_ = frame.timestamp;
    ssrc_ = frame.ssrc;
    delta = 0;
  }
  if (delta < 0) {
    next_ = frame.sequence;
    timestamp_ = frame.timestamp;
  }
  auto& slot = slots_[frame.sequence % slots_.size()];
  if (slot.full) return false;
  slot.full = true;
  slot.frame = frame;
  ++buffered_;
  return true;
}
bool JitterBuffer::pull(PacketFrame& frame) noexcept {
  if (!initialized_) return false;
  if (!playing_ && buffered_ < 3 && waited_++ < 3) return false;
  playing_ = true;
  auto& slot = slots_[next_ % slots_.size()];
  const bool found = slot.full && slot.frame.sequence == next_;
  if (found) {
    frame = slot.frame;
    slot.full = false;
    --buffered_;
  }
  ++next_;
  timestamp_ += kFrameSamples;
  return found;
}
AudioPipeline::AudioPipeline(const VoiceCodec& codec, const PacketFormat& format,
                             PlayoutBuffer& buffer, LossConcealer& conceal, std::uint32_t ssrc,
                             std::uint16_t sequence, std::uint32_t timestamp) noexcept
    : codec_(codec), format_(format), buffer_(buffer), conceal_(conceal) {
  outbound_.ssrc = ssrc;
  outbound_.sequence = sequence;
  outbound_.timestamp = timestamp;
}
VoicePacket AudioPipeline::capture(const PcmFrame& frame, bool muted) noexcept {
  if (muted) {
    PcmFrame silence{};
    codec_.encode(silence, outbound_.payload);
  } else {
    codec_.encode(frame, outbound_.payload);
  }
  const auto packet = format_.encode(outbound_);
  ++outbound_.sequence;
  outbound_.timestamp += kFrameSamples;
  return packet;
}
bool AudioPipeline::receive(std::span<const std::uint8_t> packet) noexcept {
  PacketFrame frame{};
  return format_.decode(packet, frame) && buffer_.push(frame);
}
bool AudioPipeline::playout(PcmFrame& pcm) noexcept {
  PacketFrame frame{};
  if (buffer_.pull(frame)) {
    codec_.decode(frame.payload, pcm);
    conceal_.remember(pcm);
    received_ = true;
    return true;
  }
  if (received_)
    conceal_.missing(pcm);
  else
    pcm.fill(0);
  return false;
}
}  // namespace connect_rtc
