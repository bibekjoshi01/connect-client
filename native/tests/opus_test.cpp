#include <cassert>
#include <cmath>

#include "connect/rtc/opus_audio.hpp"

int main() {
  using namespace connect_rtc;
  OpusPipeline sender(1, 65534, 0xfffff000), receiver(2, 0, 0);
  OpusPcm pcm{}, decoded{};
  OpusPacket packet{};
  long long energy = 0;
  for (int frame = 0; frame < 12; ++frame) {
    for (std::size_t i = 0; i < pcm.size(); ++i)
      pcm[i] = std::int16_t(
          8000 * std::sin(2 * 3.141592653589793 * 1000 * double(frame * 960 + i) / 48000));
    assert(sender.capture(pcm, false, packet));
    assert(packet.size() == 92 && packet[1] == 111);
    assert(receiver.receive(packet));
    assert(!receiver.receive(packet));
    receiver.playout(decoded);
    for (auto sample : decoded) energy += std::abs(int(sample));
  }
  assert(energy > 1000000);
  // A steady mute remains fixed-size and decodes to silence after codec history.
  for (int frame = 0; frame < 40; ++frame) {
    assert(sender.capture(pcm, true, packet));
    assert(receiver.receive(packet));
    receiver.playout(decoded);
  }
  for (auto sample : decoded) assert(std::abs(int(sample)) < 20);
  auto bad = packet;
  bad[1] = 0;
  assert(!receiver.receive(bad));
  assert(!receiver.receive(std::span(packet).first(91)));
  for (int i = 0; i < 30; ++i) receiver.playout(decoded);
  for (auto sample : decoded) assert(sample == 0);
  for (int frame = 0; frame < 12; ++frame) {
    assert(sender.capture(pcm, false, packet));
    assert(receiver.receive(packet));
    receiver.playout(decoded);
  }
  long long recovered = 0;
  for (auto sample : decoded) recovered += std::abs(int(sample));
  assert(recovered > 10000);
  // Exercise information above the old 8 kHz pipeline's 4 kHz cutoff.
  OpusPipeline wide_sender(3, 0, 0), wide_receiver(4, 0, 0);
  for (int frame = 0; frame < 14; ++frame) {
    for (std::size_t i = 0; i < pcm.size(); ++i)
      pcm[i] = std::int16_t(8000 * std::sin(2 * 3.141592653589793 * 10000 * double(i) / 48000));
    assert(wide_sender.capture(pcm, false, packet));
    assert(wide_receiver.receive(packet));
    wide_receiver.playout(decoded);
  }
  double real = 0, imaginary = 0;
  for (std::size_t i = 0; i < decoded.size(); ++i) {
    const auto phase = 2 * 3.141592653589793 * 10000 * double(i) / 48000;
    real += decoded[i] * std::cos(phase);
    imaginary += decoded[i] * std::sin(phase);
  }
  assert(real * real + imaginary * imaginary > 1e10);
}
