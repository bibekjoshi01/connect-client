#include "connect/rtc/opus_audio.hpp"

#include <opus.h>

#include <algorithm>
#include <stdexcept>

namespace connect_rtc {
namespace {
std::uint32_t read32(const std::uint8_t* p) noexcept {
  return (std::uint32_t(p[0]) << 24) | (std::uint32_t(p[1]) << 16) | (std::uint32_t(p[2]) << 8) |
         p[3];
}
void write32(std::uint8_t* p, std::uint32_t n) noexcept {
  for (int i = 3; i >= 0; --i) {
    p[i] = std::uint8_t(n);
    n >>= 8;
  }
}
}  // namespace
OpusCodec::OpusCodec() {
  int error = OPUS_OK;
  encoder_ = opus_encoder_create(kOpusRate, 1, OPUS_APPLICATION_VOIP, &error);
  if (encoder_ && error == OPUS_OK) decoder_ = opus_decoder_create(kOpusRate, 1, &error);
  if (!encoder_ || !decoder_ || error != OPUS_OK ||
      opus_encoder_ctl(encoder_, OPUS_SET_BITRATE(32000)) != OPUS_OK ||
      opus_encoder_ctl(encoder_, OPUS_SET_VBR(0)) != OPUS_OK ||
      opus_encoder_ctl(encoder_, OPUS_SET_DTX(0)) != OPUS_OK ||
      opus_encoder_ctl(encoder_, OPUS_SET_BANDWIDTH(OPUS_BANDWIDTH_FULLBAND)) != OPUS_OK ||
      opus_encoder_ctl(encoder_, OPUS_SET_COMPLEXITY(5)) != OPUS_OK) {
    if (encoder_) opus_encoder_destroy(encoder_);
    if (decoder_) opus_decoder_destroy(decoder_);
    throw std::runtime_error("Opus initialization failed");
  }
}
OpusCodec::~OpusCodec() {
  opus_encoder_destroy(encoder_);
  opus_decoder_destroy(decoder_);
}
bool OpusCodec::encode(const OpusPcm& pcm, bool muted, OpusPayload& payload) noexcept {
  const OpusPcm silence{};
  return opus_encode(encoder_, muted ? silence.data() : pcm.data(), kOpusSamples, payload.data(),
                     kOpusPayload) == int(kOpusPayload);
}
bool OpusCodec::decode(const OpusPayload& payload, OpusPcm& pcm) noexcept {
  return opus_decode(decoder_, payload.data(), kOpusPayload, pcm.data(), kOpusSamples, 0) ==
         int(kOpusSamples);
}
bool OpusCodec::conceal(OpusPcm& pcm) noexcept {
  return opus_decode(decoder_, nullptr, 0, pcm.data(), kOpusSamples, 0) == int(kOpusSamples);
}
OpusPacket RtpOpus::encode(const OpusFrame& frame) const noexcept {
  OpusPacket packet{};
  packet[0] = 0x80;
  packet[1] = 111;
  packet[2] = std::uint8_t(frame.sequence >> 8);
  packet[3] = std::uint8_t(frame.sequence);
  write32(packet.data() + 4, frame.timestamp);
  write32(packet.data() + 8, frame.ssrc);
  std::copy(frame.payload.begin(), frame.payload.end(), packet.begin() + 12);
  return packet;
}
bool RtpOpus::decode(std::span<const std::uint8_t> packet, OpusFrame& frame) const noexcept {
  if (packet.size() != kOpusPacket || packet[0] != 0x80 || packet[1] != 111 ||
      opus_packet_get_nb_samples(packet.data() + 12, kOpusPayload, kOpusRate) != int(kOpusSamples))
    return false;
  frame.sequence = std::uint16_t((std::uint16_t(packet[2]) << 8) | packet[3]);
  frame.timestamp = read32(packet.data() + 4);
  frame.ssrc = read32(packet.data() + 8);
  if (!frame.ssrc) return false;
  std::copy(packet.begin() + 12, packet.end(), frame.payload.begin());
  return true;
}
bool OpusJitterBuffer::push(const OpusFrame& frame) noexcept {
  if (!initialized_) {
    initialized_ = true;
    next_ = remote_sequence_ = frame.sequence;
    remote_ssrc_ = frame.ssrc;
    remote_timestamp_ = frame.timestamp;
  } else {
    const auto delta = std::uint16_t(frame.sequence - remote_sequence_);
    if (!delta || delta >= 32768 || frame.ssrc != remote_ssrc_ ||
        frame.timestamp !=
            std::uint32_t(remote_timestamp_ + std::uint32_t(delta) * std::uint32_t(kOpusSamples)))
      return false;
    remote_sequence_ = frame.sequence;
    remote_timestamp_ = frame.timestamp;
  }
  const auto distance = std::uint16_t(frame.sequence - next_);
  if (distance >= 32768) {
    if (buffered_ || missed_ < 3) return false;
    next_ = frame.sequence;
    waited_ = 0;
    playing_ = false;
  } else if (distance >= slots_.size()) {
    for (auto& slot : slots_) slot.full = false;
    next_ = frame.sequence;
    buffered_ = waited_ = 0;
    playing_ = false;
  }
  auto& slot = slots_[frame.sequence % slots_.size()];
  if (slot.full) return false;
  slot.full = true;
  slot.frame = frame;
  ++buffered_;
  return true;
}
PlayoutResult OpusJitterBuffer::pull(OpusFrame& frame) noexcept {
  if (!initialized_) return PlayoutResult::waiting;
  if (!playing_) {
    if (buffered_ < 3 && ++waited_ < 3) return PlayoutResult::waiting;
    playing_ = true;
  }
  auto& slot = slots_[next_ % slots_.size()];
  ++next_;
  if (slot.full && slot.frame.sequence == std::uint16_t(next_ - 1)) {
    frame = slot.frame;
    slot.full = false;
    --buffered_;
    missed_ = 0;
    return PlayoutResult::packet;
  }
  ++missed_;
  return PlayoutResult::missing;
}
OpusPipeline::OpusPipeline(std::uint32_t ssrc, std::uint16_t sequence, std::uint32_t timestamp) {
  if (!ssrc) throw std::invalid_argument("Invalid audio source");
  outbound_.ssrc = ssrc;
  outbound_.sequence = sequence;
  outbound_.timestamp = timestamp;
}
bool OpusPipeline::capture(const OpusPcm& pcm, bool muted, OpusPacket& packet) noexcept {
  if (!codec_.encode(pcm, muted, outbound_.payload)) return false;
  packet = format_.encode(outbound_);
  ++outbound_.sequence;
  outbound_.timestamp += kOpusSamples;
  return true;
}
bool OpusPipeline::receive(std::span<const std::uint8_t> packet) noexcept {
  OpusFrame frame{};
  return format_.decode(packet, frame) && buffer_.push(frame);
}
bool OpusPipeline::playout(OpusPcm& pcm) noexcept {
  pcm.fill(0);
  OpusFrame frame{};
  const auto result = buffer_.pull(frame);
  if (result == PlayoutResult::waiting) return false;
  if (result == PlayoutResult::packet && codec_.decode(frame.payload, pcm)) {
    losses_ = 0;
    return true;
  }
  if (++losses_ <= 3 && codec_.conceal(pcm)) return false;
  pcm.fill(0);
  return false;
}
}  // namespace connect_rtc
