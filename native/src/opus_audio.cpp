#include "connect/rtc/opus_audio.hpp"

#include <opus.h>

#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace connect_rtc {
namespace {
constexpr std::array kBitrates{16000, 24000, 32000};
// Fill the negotiated payload buckets. Encoding at 12 or 20 kbps used the
// same wire bandwidth after padding and left fewer bits for speech and FEC.
constexpr std::array kInteractiveBitrates{16000, 24000, 32000, 40000};
constexpr unsigned kConcealmentFrames = 3;
constexpr std::size_t kRtpHeader = 12;
constexpr int kBlendSamples = 96;
constexpr int kSpliceStart =
    (static_cast<int>(kOpusSamples) - kMaxPlayoutAdjustment - kBlendSamples) / 2;
constexpr unsigned kAdjustmentInterval = 5;

int matching_splice(const OpusPcm& frame) noexcept {
  // Match a period of voiced speech so the overlap preserves its waveform.
  // Apply a small correction in quiet audio and wait when no splice matches.
  constexpr int step = 4;
  constexpr int minimum_lag = kOpusRate / 500;
  constexpr double quiet_energy = 2.0 * (kBlendSamples / step) * 32 * 32;
  double best_score = .85;
  int best_lag = 0;
  for (int lag = minimum_lag; lag <= kMaxPlayoutAdjustment; lag += step) {
    double overlap = 0, energy = 0;
    for (int i = kSpliceStart; i < kSpliceStart + kBlendSamples; i += step) {
      const double a = frame[i], b = frame[i + lag];
      overlap += a * b;
      energy += a * a + b * b;
    }
    if (energy <= quiet_energy) return lag;
    const double score = 2 * overlap / energy;
    if (score > .995) return lag;
    if (score > best_score) {
      best_score = score;
      best_lag = lag;
    }
  }
  return best_lag;
}

bool valid_payload_size(std::size_t size, OpusProfile profile) noexcept {
  return size == 80 || (profile != OpusProfile::compatible && (size == 40 || size == 60)) ||
         (profile == OpusProfile::interactive && size == 100);
}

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
OpusCodec::OpusCodec(OpusProfile profile) : profile_(profile) {
  int error = OPUS_OK;
  encoder_ = opus_encoder_create(kOpusRate, 1, OPUS_APPLICATION_VOIP, &error);
  if (encoder_ && error == OPUS_OK) decoder_ = opus_decoder_create(kOpusRate, 1, &error);
  if (!encoder_ || !decoder_ || error != OPUS_OK || !set_bitrate(kBitrates.back()) ||
      opus_encoder_ctl(encoder_, OPUS_SET_VBR(0)) != OPUS_OK ||
      opus_encoder_ctl(encoder_, OPUS_SET_DTX(0)) != OPUS_OK ||
      opus_encoder_ctl(
          encoder_, OPUS_SET_INBAND_FEC(profile == OpusProfile::interactive ? 1 : 0)) != OPUS_OK ||
      (profile == OpusProfile::interactive && !set_expected_loss(5)) ||
      opus_encoder_ctl(encoder_, OPUS_SET_BANDWIDTH(profile == OpusProfile::compatible
                                                        ? OPUS_BANDWIDTH_FULLBAND
                                                        : OPUS_AUTO)) != OPUS_OK ||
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
bool OpusCodec::set_bitrate(int bitrate) noexcept {
  return opus_encoder_ctl(encoder_, OPUS_SET_BITRATE(bitrate)) == OPUS_OK;
}
bool OpusCodec::set_expected_loss(int loss) noexcept {
  return opus_encoder_ctl(encoder_, OPUS_SET_PACKET_LOSS_PERC(loss)) == OPUS_OK;
}
std::size_t OpusCodec::encode(const OpusPcm& pcm, bool muted, OpusPayload& payload) noexcept {
  const OpusPcm silence{};
  const auto bytes = opus_encode(encoder_, muted ? silence.data() : pcm.data(), kOpusSamples,
                                 payload.data(), kOpusPayload);
  if (bytes <= 0) return 0;
  if (profile_ != OpusProfile::interactive) return static_cast<std::size_t>(bytes);
  const auto bucket = std::max(40, ((bytes + 19) / 20) * 20);
  if (bucket > bytes && opus_packet_pad(payload.data(), bytes, bucket) != OPUS_OK) return 0;
  return static_cast<std::size_t>(bucket);
}
bool OpusCodec::decode(std::span<const std::uint8_t> payload, OpusPcm& pcm, bool fec) noexcept {
  const auto size = static_cast<opus_int32>(payload.size());
  if (fec && opus_packet_has_lbrr(payload.data(), size) != 1) return false;
  return opus_decode(decoder_, payload.data(), size, pcm.data(), kOpusSamples, fec ? 1 : 0) ==
         int(kOpusSamples);
}
bool OpusCodec::conceal(OpusPcm& pcm) noexcept {
  return opus_decode(decoder_, nullptr, 0, pcm.data(), kOpusSamples, 0) == int(kOpusSamples);
}
std::size_t RtpOpus::encode(const OpusFrame& frame, OpusPacket& packet) noexcept {
  if (frame.payload_size > frame.payload.size() || !frame.payload_size) return 0;
  packet[0] = 0x80;
  packet[1] = 111;
  packet[2] = std::uint8_t(frame.sequence >> 8);
  packet[3] = std::uint8_t(frame.sequence);
  write32(packet.data() + 4, frame.timestamp);
  write32(packet.data() + 8, frame.ssrc);
  std::copy_n(frame.payload.begin(), frame.payload_size, packet.begin() + kRtpHeader);
  return kRtpHeader + frame.payload_size;
}
bool RtpOpus::decode(std::span<const std::uint8_t> packet, OpusFrame& frame,
                     OpusProfile profile) noexcept {
  if (packet.size() <= kRtpHeader || !valid_payload_size(packet.size() - kRtpHeader, profile) ||
      packet[0] != 0x80 || packet[1] != 111)
    return false;
  const auto payload = packet.subspan(kRtpHeader);
  if (opus_packet_get_nb_samples(payload.data(), static_cast<opus_int32>(payload.size()),
                                 kOpusRate) != int(kOpusSamples))
    return false;
  frame.sequence = std::uint16_t((std::uint16_t(packet[2]) << 8) | packet[3]);
  frame.timestamp = read32(packet.data() + 4);
  frame.ssrc = read32(packet.data() + 8);
  if (!frame.ssrc) return false;
  frame.payload_size = payload.size();
  std::copy(payload.begin(), payload.end(), frame.payload.begin());
  return true;
}
OpusJitterBuffer::OpusJitterBuffer(bool adaptive)
    : adaptive_(adaptive), target_(adaptive ? 2 : 3) {}

bool OpusJitterBuffer::push(const OpusFrame& frame) noexcept {
  if (!initialized_) {
    initialized_ = true;
    next_ = remote_sequence_ = frame.sequence;
    remote_ssrc_ = frame.ssrc;
    remote_timestamp_ = frame.timestamp;
  } else {
    const auto delta = static_cast<std::int16_t>(frame.sequence - remote_sequence_);
    if (!delta || (!adaptive_ && delta < 0) || delta < -static_cast<int>(slots_.size()) ||
        frame.ssrc != remote_ssrc_ ||
        frame.timestamp != remote_timestamp_ + std::uint32_t(delta) * std::uint32_t(kOpusSamples))
      return false;
    if (delta > 0) {
      remote_sequence_ = frame.sequence;
      remote_timestamp_ = frame.timestamp;
    }
  }
  if (adaptive_ && !playing_ && missed_ >= kConcealmentFrames && buffered_ == 0 &&
      frame.sequence == remote_sequence_) {
    // A starved playout clock has no useful deadline for this new burst.
    // Pick up at its first new packet instead of playing the gap twice.
    next_ = frame.sequence;
  }
  const auto distance = std::uint16_t(frame.sequence - next_);
  if (distance >= 32768) {
    const bool startup_reorder = adaptive_ && !playing_ && missed_ == 0 &&
                                 std::uint16_t(next_ - frame.sequence) <= target_ &&
                                 std::uint16_t(remote_sequence_ - frame.sequence) < slots_.size();
    if (!startup_reorder && (frame.sequence != remote_sequence_ || buffered_ || missed_ < 3))
      return false;
    // Before the first frame plays, move the cursor back within the startup
    // window. Keep the original deadline for starting playout.
    next_ = frame.sequence;
    if (!startup_reorder) {
      waited_ = 0;
      playing_ = false;
    }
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
    if (buffered_ == 0) return PlayoutResult::waiting;
    if (buffered_ < target_ && ++waited_ < target_) return PlayoutResult::waiting;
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
  if (adaptive_ && buffered_ == 0 && missed_ >= kConcealmentFrames) {
    playing_ = false;
    waited_ = 0;
    target_ = std::min(target_ + 1, 8u);
    low_jitter_frames_ = 0;
  }
  return PlayoutResult::missing;
}
const OpusFrame* OpusJitterBuffer::next_frame() const noexcept {
  const auto& slot = slots_[next_ % slots_.size()];
  return slot.full && slot.frame.sequence == next_ ? &slot.frame : nullptr;
}
void OpusJitterBuffer::update_target(double jitter_ms) noexcept {
  const auto desired =
      static_cast<unsigned>(std::clamp(2 + static_cast<int>(jitter_ms / 10), 2, 8));
  if (desired > target_) {
    target_ = desired;
    low_jitter_frames_ = 0;
  } else if (desired < target_) {
    if (++low_jitter_frames_ >= 100) {
      --target_;
      low_jitter_frames_ = 0;
    }
  } else {
    low_jitter_frames_ = 0;
  }
}
int OpusJitterBuffer::adjustment_direction() const noexcept {
  if (!adaptive_ || !playing_) return 0;
  if (buffered_ + 1 < target_) return 1;
  if (buffered_ > target_ + 1) return -1;
  return 0;
}

OpusPipeline::OpusPipeline(std::uint32_t ssrc, std::uint16_t sequence, std::uint32_t timestamp,
                           OpusProfile profile)
    : profile_(profile), codec_(profile), buffer_(profile == OpusProfile::interactive) {
  if (!ssrc) throw std::invalid_argument("Invalid audio source");
  outbound_.ssrc = ssrc;
  outbound_.sequence = sequence;
  outbound_.timestamp = timestamp;
}
std::size_t OpusPipeline::capture(const OpusPcm& pcm, bool muted, OpusPacket& packet) noexcept {
  if (!adapt_bitrate()) return 0;
  outbound_.payload_size = codec_.encode(pcm, muted, outbound_.payload);
  if (!valid_payload_size(outbound_.payload_size, profile_)) return 0;
  if (rate_frames_ < kOpusFeedbackFrames) ++rate_frames_;
  const auto size = RtpOpus::encode(outbound_, packet);
  ++outbound_.sequence;
  outbound_.timestamp += kOpusSamples;
  return size;
}
bool OpusPipeline::receive(std::span<const std::uint8_t> packet,
                           std::uint64_t arrival_ns) noexcept {
  OpusFrame frame{};
  if (!RtpOpus::decode(packet, frame, profile_) || !buffer_.push(frame)) return false;
  if (arrival_ns) observe_arrival(frame.timestamp, arrival_ns);
  return true;
}
void OpusPipeline::observe_arrival(std::uint32_t stamp, std::uint64_t arrival_ns) noexcept {
  if (last_arrival_) {
    const auto media_samples = static_cast<std::int32_t>(stamp - last_stamp_);
    // Reordered packets can fill a playout hole without moving the arrival
    // estimator backwards or making the next in-order packet look delayed.
    if (media_samples <= 0 || arrival_ns < last_arrival_) return;
    const auto elapsed_ms = static_cast<double>(arrival_ns - last_arrival_) / 1e6;
    const auto transit_change = elapsed_ms - media_samples / 48.0;
    const auto difference = std::min(std::abs(transit_change), 1000.0);
    jitter_ms_ += (difference - jitter_ms_) / 16.0;
    // Build headroom on a sudden increase in transit delay. The average is
    // still used for reporting and the target shrinks only on sustained calm.
    if (profile_ == OpusProfile::interactive)
      buffer_.update_target(std::max(jitter_ms_, transit_change / 2.0));
  }
  last_arrival_ = arrival_ns;
  last_stamp_ = stamp;
}
bool OpusPipeline::playout(OpusPcm& pcm, OpusFrameKind* kind) noexcept {
  pcm.fill(0);
  OpusFrame frame{};
  const auto result = buffer_.pull(frame);
  if (result == PlayoutResult::waiting) {
    if (kind) *kind = OpusFrameKind::waiting;
    return false;
  }
  const bool received = result == PlayoutResult::packet &&
                        codec_.decode(std::span(frame.payload).first(frame.payload_size), pcm);
  const auto* next = buffer_.next_frame();
  const bool repaired =
      result == PlayoutResult::missing && profile_ == OpusProfile::interactive && next &&
      codec_.decode(std::span(next->payload).first(next->payload_size), pcm, true);
  if (kind) {
    *kind = received   ? OpusFrameKind::decoded
            : repaired ? OpusFrameKind::repaired
                       : OpusFrameKind::concealed;
  }
  observe_playout(received, received || repaired);
  if (received || repaired) {
    losses_ = 0;
    return true;
  }
  if (++losses_ <= kConcealmentFrames && codec_.conceal(pcm)) return false;
  pcm.fill(0);
  return false;
}
std::size_t OpusPipeline::render(OpusPlayout& output, OpusDecodedFrame* analysis) noexcept {
  OpusPcm scratch{};
  auto& frame = analysis ? analysis->pcm : scratch;
  const bool decoded = playout(frame, analysis ? &analysis->kind : nullptr);
  const bool can_adjust = frames_until_adjustment_ == 0;
  if (!can_adjust) --frames_until_adjustment_;
  const int direction = decoded && can_adjust ? buffer_.adjustment_direction() : 0;
  const int adjustment = direction == 0 ? 0 : direction * matching_splice(frame);
  if (adjustment == 0) {
    std::copy(frame.begin(), frame.end(), output.begin());
    return frame.size();
  }
  frames_until_adjustment_ = kAdjustmentInterval - 1;
  const int splice = kSpliceStart + std::max(0, adjustment);
  std::copy_n(frame.begin(), splice, output.begin());
  for (int i = 0; i < kBlendSamples; ++i) {
    const auto index = splice + i;
    output[index] = static_cast<std::int16_t>(
        (frame[index] * (kBlendSamples - i) + frame[index - adjustment] * i) / kBlendSamples);
  }
  std::copy(frame.begin() + splice + kBlendSamples - adjustment, frame.end(),
            output.begin() + splice + kBlendSamples);
  return static_cast<std::size_t>(static_cast<int>(frame.size()) + adjustment);
}
OpusQuality OpusPipeline::quality() const noexcept {
  return {total_frames_, total_missing_, static_cast<unsigned>(jitter_ms_ + .5), buffer_.delay_ms(),
          total_concealed_};
}
void OpusPipeline::observe_playout(bool received, bool decoded) noexcept {
  ++total_frames_;
  if (!received) ++total_missing_;
  if (!decoded) ++total_concealed_;
  if (profile_ == OpusProfile::compatible) return;
  if (!received) ++missing_frames_;
  if (++observed_frames_ < kOpusFeedbackFrames) return;
  report_ = static_cast<int>(missing_frames_);
  observed_frames_ = missing_frames_ = 0;
}
int OpusPipeline::take_feedback() noexcept {
  const auto report = report_;
  report_ = -1;
  return report;
}
bool OpusPipeline::apply_feedback(unsigned missing_frames, unsigned jitter_ms,
                                  int rtt_ms) noexcept {
  if (profile_ == OpusProfile::compatible || missing_frames > kOpusFeedbackFrames ||
      jitter_ms > 1000 || rtt_ms < -1 || rtt_ms > 4000)
    return false;
  // Only keep the latest report if multiple reports arrive in one capture window.
  peer_report_ = static_cast<int>(missing_frames);
  peer_jitter_ = jitter_ms;
  peer_rtt_ = rtt_ms;
  if (rtt_ms >= 0 && (min_rtt_ < 0 || rtt_ms < min_rtt_)) min_rtt_ = rtt_ms;
  return true;
}
void OpusPipeline::reset_network_estimate() noexcept {
  peer_report_ = peer_rtt_ = min_rtt_ = -1;
  clean_reports_ = 0;
}
bool OpusPipeline::adapt_bitrate() noexcept {
  if (rate_frames_ < kOpusFeedbackFrames || peer_report_ < 0) return true;
  const auto missing = peer_report_;
  peer_report_ = -1;
  rate_frames_ = 0;
  const bool interactive = profile_ == OpusProfile::interactive;
  const bool delayed = interactive && peer_rtt_ >= 0 && peer_rtt_ - min_rtt_ >= 120;
  const bool variable_arrivals = interactive && peer_jitter_ >= 30;
  if (interactive && !codec_.set_expected_loss(std::clamp(missing * 2, 5, 25))) return false;
  const std::span<const int> rates =
      interactive ? std::span<const int>(kInteractiveBitrates) : std::span<const int>(kBitrates);
  auto next_rate = rate_index_;
  if (missing >= 8) {
    next_rate = 0;
    clean_reports_ = 0;
  } else if (missing >= 2 || delayed) {
    if (next_rate > 0) --next_rate;
    clean_reports_ = 0;
  } else if (missing == 0 && !variable_arrivals && next_rate + 1 < rates.size()) {
    if (++clean_reports_ == 5) {
      ++next_rate;
      clean_reports_ = 0;
    }
  } else {
    clean_reports_ = 0;
  }
  if (next_rate == rate_index_) return true;
  if (!codec_.set_bitrate(rates[next_rate])) return false;
  rate_index_ = next_rate;
  return true;
}
}  // namespace connect_rtc
