#pragma once

#include <array>
#include <cstdint>
#include <span>

struct OpusEncoder;
struct OpusDecoder;

namespace connect_rtc {
inline constexpr int kOpusRate = 48000;
inline constexpr std::size_t kOpusSamples = 960;
inline constexpr std::size_t kOpusPayload = 100;
inline constexpr std::size_t kOpusPacket = 12 + kOpusPayload;
inline constexpr unsigned kOpusFeedbackFrames = 50;
enum class OpusProfile { compatible, adaptive, interactive };
inline constexpr int kMaxPlayoutAdjustment = kOpusRate / 100;
using OpusPlayout = std::array<std::int16_t, kOpusSamples + kMaxPlayoutAdjustment>;
using OpusPcm = std::array<std::int16_t, kOpusSamples>;
using OpusPayload = std::array<std::uint8_t, kOpusPayload>;
using OpusPacket = std::array<std::uint8_t, kOpusPacket>;

enum class OpusFrameKind { waiting, decoded, repaired, concealed };

struct OpusDecodedFrame {
  OpusPcm pcm{};
  OpusFrameKind kind{OpusFrameKind::waiting};
};

// Keep the codec independent of packetization, playout policy and device I/O.
class OpusCodec {
 public:
  explicit OpusCodec(OpusProfile profile);
  ~OpusCodec();
  OpusCodec(const OpusCodec&) = delete;
  OpusCodec& operator=(const OpusCodec&) = delete;
  bool set_bitrate(int bitrate) noexcept;
  bool set_expected_loss(int loss) noexcept;
  std::size_t encode(const OpusPcm& pcm, bool muted, OpusPayload& payload) noexcept;
  bool decode(std::span<const std::uint8_t> payload, OpusPcm& pcm, bool fec = false) noexcept;
  bool conceal(OpusPcm& pcm) noexcept;

 private:
  OpusEncoder* encoder_{};
  OpusDecoder* decoder_{};
  OpusProfile profile_;
};

struct OpusFrame {
  std::uint16_t sequence{};
  std::uint32_t timestamp{}, ssrc{};
  OpusPayload payload{};
  std::size_t payload_size{};
};
class RtpOpus {
 public:
  static std::size_t encode(const OpusFrame& frame, OpusPacket& packet) noexcept;
  static bool decode(std::span<const std::uint8_t> packet, OpusFrame& frame,
                     OpusProfile profile) noexcept;
};

enum class PlayoutResult { waiting, packet, missing };
class OpusJitterBuffer {
 public:
  explicit OpusJitterBuffer(bool adaptive);
  bool push(const OpusFrame& frame) noexcept;
  PlayoutResult pull(OpusFrame& frame) noexcept;
  const OpusFrame* next_frame() const noexcept;
  void update_target(double jitter_ms) noexcept;
  int adjustment_direction() const noexcept;
  unsigned delay_ms() const noexcept { return target_ * 20; }

 private:
  struct Slot {
    bool full{};
    OpusFrame frame{};
  };
  std::array<Slot, 16> slots_{};
  std::uint32_t remote_ssrc_{}, remote_timestamp_{};
  std::uint16_t next_{}, remote_sequence_{};
  bool adaptive_, initialized_{}, playing_{};
  unsigned buffered_{}, waited_{}, missed_{}, target_, low_jitter_frames_{};
};

struct OpusQuality {
  unsigned frames{}, missing{}, jitter_ms{}, buffer_ms{}, concealed{};
};

// Android/JNI serializes access; this facade owns no sockets or platform state.
class OpusPipeline {
 public:
  OpusPipeline(std::uint32_t ssrc, std::uint16_t sequence, std::uint32_t timestamp,
               OpusProfile profile);
  std::size_t capture(const OpusPcm& pcm, bool muted, OpusPacket& packet) noexcept;
  bool receive(std::span<const std::uint8_t> packet, std::uint64_t arrival_ns = 0) noexcept;
  bool playout(OpusPcm& pcm, OpusFrameKind* kind = nullptr) noexcept;
  std::size_t render(OpusPlayout& pcm, OpusDecodedFrame* analysis = nullptr) noexcept;
  int take_feedback() noexcept;
  bool apply_feedback(unsigned missing_frames, unsigned jitter_ms = 0, int rtt_ms = -1) noexcept;
  void reset_network_estimate() noexcept;
  OpusQuality quality() const noexcept;

 private:
  bool adapt_bitrate() noexcept;
  void observe_playout(bool received, bool decoded) noexcept;
  void observe_arrival(std::uint32_t stamp, std::uint64_t arrival_ns) noexcept;

  OpusProfile profile_;
  OpusCodec codec_;
  OpusJitterBuffer buffer_;
  OpusFrame outbound_{};
  unsigned losses_{};
  unsigned frames_until_adjustment_{};
  unsigned observed_frames_{}, missing_frames_{};
  int report_{-1}, peer_report_{-1};
  unsigned rate_frames_{kOpusFeedbackFrames}, clean_reports_{};
  std::size_t rate_index_{2};
  unsigned peer_jitter_{}, total_frames_{}, total_missing_{}, total_concealed_{};
  int peer_rtt_{-1}, min_rtt_{-1};
  std::uint32_t last_stamp_{};
  std::uint64_t last_arrival_{};
  double jitter_ms_{};
};
}  // namespace connect_rtc
