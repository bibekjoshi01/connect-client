#include "connect/rtc/audio.hpp"

#include <array>
#include <cstdlib>
#include <iostream>
#include <limits>

using namespace connect_rtc;
void check(bool ok, const char* what) {
  if (!ok) {
    std::cerr << what << '\n';
    std::exit(1);
  }
}
int main() {
  // Independent G.711 vectors cross-checked against CPython audioop (ITU algorithm).
  const std::array<int, 11> samples{0, 1, -1, 32, -32, 1000, -1000, 30000, -30000, 32767, -32768};
  const std::array<unsigned, 11> encoded{0xff, 0xff, 0x7e, 0xfb, 0x7b, 0xce,
                                         0x4e, 0x82, 0x02, 0x80, 0x00};
  for (std::size_t i = 0; i < samples.size(); ++i)
    check(PcmuCodec::encode_sample(static_cast<std::int16_t>(samples[i])) == encoded[i],
          "G.711 vector");
  for (unsigned i = 0; i < 256; ++i) {
    const auto pcm = PcmuCodec::decode_sample(static_cast<std::uint8_t>(i));
    check(PcmuCodec::encode_sample(pcm) == (i == 0x7f ? 0xff : i), "G.711 round trip");
  }
  std::uint64_t digest = 14695981039346656037ULL;
  for (int sample = -32768; sample <= 32767; ++sample) {
    digest =
        (digest ^ PcmuCodec::encode_sample(static_cast<std::int16_t>(sample))) * 1099511628211ULL;
  }
  check(digest == 15415298121806098065ULL, "exhaustive independent G.711 reference");
  PcmuCodec codec;
  RtpPcmu format;
  JitterBuffer jitter;
  DecayConcealer loss;
  AudioPipeline pipeline(codec, format, jitter, loss, 0x12345678, 65535, 0xffffff60);
  PcmFrame input{}, output{};
  input.fill(1000);
  const auto first = pipeline.capture(input);
  check(first[0] == 0x80 && first[1] == 0 && first[2] == 0xff && first[3] == 0xff &&
            first[8] == 0x12 && first[11] == 0x78 && first[12] == 0xce,
        "RTP network byte order");
  auto second = pipeline.capture(input);
  const auto third = pipeline.capture(input);
  check(second[2] == 0 && second[3] == 0 && second[4] == 0 && second[7] == 0, "RTP wraps");
  check(pipeline.receive(second) && pipeline.receive(first) && pipeline.receive(third),
        "reordering");
  check(!pipeline.receive(second), "duplicate rejection");
  check(pipeline.playout(output) && output[0] == 988, "ordered playout");
  check(pipeline.playout(output) && pipeline.playout(output), "playout progression");
  check(!pipeline.receive(first), "late rejection");
  check(!pipeline.playout(output) && output[0] == 741, "loss decay");
  for (int i = 0; i < 10; ++i) pipeline.playout(output);
  check(output[0] == 0, "bounded concealment");
  auto bad = first;
  bad[0] = 0x90;
  check(!pipeline.receive(bad), "extensions rejected");
  bad = first;
  bad[1] = 8;
  check(!pipeline.receive(bad), "unsupported payload rejected");
  check(!pipeline.receive(std::span(first).first(10)), "short packet rejected");
  bad = third;
  bad[11] = 0;
  check(!pipeline.receive(bad), "SSRC switch rejected");
  auto muted = pipeline.capture(input, true);
  check(muted[12] == 0xff, "mute emits encoded silence");
  jitter.reset();
  PacketFrame frame{100, 16000, 7, {}};
  check(jitter.push(frame), "initial buffer");
  frame.sequence = 99;
  frame.timestamp = 1;
  check(!jitter.push(frame), "inconsistent timestamp");
  frame = PacketFrame{120, 19200, 7, {}};
  check(jitter.push(frame), "stalled stream resync");
  check(!jitter.pull(frame) && !jitter.pull(frame) && !jitter.pull(frame), "startup delay bound");
  check(jitter.pull(frame) && frame.sequence == 120, "resync playout");
  // Arbitrary bytes and boundary lengths must never access outside a packet.
  for (std::size_t length = 0; length <= kPacketBytes; ++length) {
    std::array<std::uint8_t, kPacketBytes> bytes{};
    PacketFrame parsed;
    check(!format.decode(std::span(bytes).first(length), parsed), "malformed packet rejection");
  }
  std::cout << "Native codec, RTP, bounded jitter, loss concealment and mute passed\n";
}
