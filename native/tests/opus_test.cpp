#include <opus.h>

#include <cassert>
#include <cmath>

#include "connect/rtc/opus_audio.hpp"

int main() {
  using namespace connect_rtc;
  OpusPipeline sender(1, 65534, 0xfffff000, OpusProfile::compatible);
  OpusPipeline receiver(2, 0, 0, OpusProfile::compatible);
  OpusPcm pcm{}, decoded{};
  OpusPacket packet{};
  long long energy = 0;
  for (int frame = 0; frame < 12; ++frame) {
    for (std::size_t i = 0; i < pcm.size(); ++i)
      pcm[i] = std::int16_t(
          8000 * std::sin(2 * 3.141592653589793 * 1000 * double(frame * 960 + i) / 48000));
    assert(sender.capture(pcm, false, packet) == 92 && packet[1] == 111);
    assert(receiver.receive(std::span(packet).first(92)));
    assert(!receiver.receive(std::span(packet).first(92)));
    receiver.playout(decoded);
    for (auto sample : decoded) energy += std::abs(int(sample));
  }
  assert(energy > 1000000);
  // A steady mute remains fixed-size and decodes to silence after codec history.
  for (int frame = 0; frame < 40; ++frame) {
    assert(sender.capture(pcm, true, packet));
    assert(receiver.receive(std::span(packet).first(92)));
    receiver.playout(decoded);
  }
  for (auto sample : decoded) assert(std::abs(int(sample)) < 20);
  auto bad = packet;
  bad[1] = 0;
  assert(!receiver.receive(std::span(bad).first(92)));
  assert(!receiver.receive(std::span(packet).first(91)));
  for (int i = 0; i < 30; ++i) receiver.playout(decoded);
  for (auto sample : decoded) assert(sample == 0);
  for (int frame = 0; frame < 12; ++frame) {
    assert(sender.capture(pcm, false, packet));
    assert(receiver.receive(std::span(packet).first(92)));
    receiver.playout(decoded);
  }
  long long recovered = 0;
  for (auto sample : decoded) recovered += std::abs(int(sample));
  assert(recovered > 10000);
  // Exercise information above the old 8 kHz pipeline's 4 kHz cutoff.
  OpusPipeline wide_sender(3, 0, 0, OpusProfile::compatible);
  OpusPipeline wide_receiver(4, 0, 0, OpusProfile::compatible);
  for (int frame = 0; frame < 14; ++frame) {
    for (std::size_t i = 0; i < pcm.size(); ++i)
      pcm[i] = std::int16_t(8000 * std::sin(2 * 3.141592653589793 * 10000 * double(i) / 48000));
    assert(wide_sender.capture(pcm, false, packet));
    assert(wide_receiver.receive(std::span(packet).first(92)));
    wide_receiver.playout(decoded);
  }
  double real = 0, imaginary = 0;
  for (std::size_t i = 0; i < decoded.size(); ++i) {
    const auto phase = 2 * 3.141592653589793 * 10000 * double(i) / 48000;
    real += decoded[i] * std::cos(phase);
    imaginary += decoded[i] * std::sin(phase);
  }
  assert(real * real + imaginary * imaginary > 1e10);

  OpusPipeline adaptive_sender(5, 65534, 0xfffff000, OpusProfile::adaptive);
  OpusPipeline adaptive_receiver(6, 0, 0, OpusProfile::adaptive);
  assert(adaptive_receiver.take_feedback() == -1);
  assert(!adaptive_sender.apply_feedback(kOpusFeedbackFrames + 1));
  assert(!sender.apply_feedback(8));

  // Simulate missing playout deadlines. The receiver counts three misses in the
  // first complete window and sends feedback to the other endpoint's encoder.
  for (unsigned tick = 0; tick < kOpusFeedbackFrames + 2; ++tick) {
    assert(adaptive_sender.capture(pcm, false, packet) == 92);
    if (tick != 8 && tick != 24 && tick != 40)
      assert(adaptive_receiver.receive(std::span(packet).first(92)));
    adaptive_receiver.playout(decoded);
  }
  const auto missed = adaptive_receiver.take_feedback();
  assert(missed == 3);
  assert(adaptive_receiver.take_feedback() == -1);
  assert(adaptive_sender.apply_feedback(missed));
  auto bytes = adaptive_sender.capture(pcm, false, packet);
  assert(bytes == 72);
  auto audio = std::span(packet).first(bytes);
  assert(adaptive_receiver.receive(audio));
  assert(!receiver.receive(audio));

  // Repeated or stale reports cannot make the encoder step down more than once
  // per capture window. High loss then moves to the low bitrate.
  assert(adaptive_sender.apply_feedback(10));
  for (unsigned tick = 1; tick < kOpusFeedbackFrames; ++tick) {
    assert(adaptive_sender.capture(pcm, tick % 2 == 0, packet) == 72);
  }
  assert(adaptive_sender.capture(pcm, false, packet) == 52);
  assert(adaptive_receiver.receive(std::span(packet).first(52)));
  assert(!adaptive_receiver.receive(std::span(packet).first(51)));

  // Recover gradually to 24 and 32 kbps after sustained clean feedback.
  for (unsigned report = 0; report < 10; ++report) {
    assert(adaptive_sender.apply_feedback(0));
    for (unsigned tick = 0; tick < kOpusFeedbackFrames; ++tick) {
      bytes = adaptive_sender.capture(pcm, false, packet);
      if (tick + 1 == kOpusFeedbackFrames) {
        assert(bytes == (report < 4 ? 52 : (report < 9 ? 72 : 92)));
      }
    }
  }

  OpusPipeline udp_sender(7, 6000, 0, OpusProfile::interactive);
  OpusPipeline udp_receiver(8, 0, 0, OpusProfile::interactive);
  std::array<OpusPacket, 8> burst{};
  for (auto& part : burst) assert(udp_sender.capture(pcm, true, part) == 92);
  for (const auto index : {0, 2, 1, 3, 4, 5, 6, 7}) {
    assert(udp_receiver.receive(std::span(burst[index]).first(92), (index + 1) * 20000000ULL));
  }
  OpusPlayout rendered{};
  assert(udp_receiver.render(rendered) == kOpusSamples - kOpusRate / 500);
  assert(udp_receiver.quality().frames == 1);

  // A persistent queue mismatch can occur on either route even if every
  // packet arrives. Changing the buffer delay must preserve voiced audio.
  for (const bool growing : {false, true}) {
    OpusPipeline voiced_sender(11, 0, 0, OpusProfile::interactive);
    OpusPipeline paced(12, 0, 0, OpusProfile::interactive);
    OpusPipeline reference(13, 0, 0, OpusProfile::interactive);
    for (std::size_t i = 0; i < pcm.size(); ++i)
      pcm[i] = std::int16_t(10000 * std::sin(2 * 3.141592653589793 * double(i) / 192));
    std::uint64_t arrival = 20000000;
    auto deliver = [&] {
      const auto size = voiced_sender.capture(pcm, false, packet);
      assert(paced.receive(std::span(packet).first(size), arrival));
      assert(reference.receive(std::span(packet).first(size), arrival));
      arrival += 20000000;
    };
    if (!growing) {
      for (int i = 0; i < 6; ++i) deliver();
    }
    int corrections = 0;
    for (int tick = 0; tick < 60; ++tick) {
      if (growing && tick == 18) arrival += 80000000;
      deliver();
      const auto size = paced.render(rendered);
      reference.playout(decoded);
      if (tick < 20 || size == kOpusSamples) continue;
      assert(growing ? size > kOpusSamples : size < kOpusSamples);
      ++corrections;
      double error = 0, signal = 0;
      for (std::size_t i = 0; i < size; ++i) {
        const double clean = decoded[i % decoded.size()];
        const double difference = rendered[i] - clean;
        error += difference * difference;
        signal += clean * clean;
      }
      assert(signal > 0 && error < signal * .08);
    }
    assert(corrections > 0 && corrections <= 8);
    assert(paced.quality().missing == 0);
  }

  // The first datagram can arrive out of sequence. Preserve earlier audio
  // within the startup window, including sequence wrap, without replaying it.
  OpusJitterBuffer startup_buffer(true);
  OpusFrame early{}, later{}, first_played{};
  early.ssrc = later.ssrc = 7;
  early.sequence = 65535;
  early.timestamp = 0xfffffe20;
  later.sequence = 0;
  later.timestamp = early.timestamp + kOpusSamples;
  assert(startup_buffer.push(later));
  assert(startup_buffer.pull(first_played) == PlayoutResult::waiting);
  assert(startup_buffer.push(early));
  assert(startup_buffer.pull(first_played) == PlayoutResult::packet);
  assert(first_played.sequence == early.sequence);
  assert(!startup_buffer.push(early));
  assert(startup_buffer.pull(first_played) == PlayoutResult::packet);
  assert(first_played.sequence == later.sequence);

  // Resume after starvation at the first useful new sequence, with enough
  // headroom to tolerate a burst instead of concealing the same gap again.
  for (const std::uint16_t resumed_at : {2, 16}) {
    OpusJitterBuffer recovering(true);
    auto frame = [](std::uint16_t sequence) {
      return OpusFrame{sequence, sequence * std::uint32_t(kOpusSamples), 1};
    };
    assert(recovering.push(frame(0)) && recovering.push(frame(1)));
    assert(recovering.pull(first_played) == PlayoutResult::packet);
    assert(recovering.pull(first_played) == PlayoutResult::packet);
    for (int i = 0; i < 3; ++i) assert(recovering.pull(first_played) == PlayoutResult::missing);
    for (int i = 0; i < 8; ++i) assert(recovering.pull(first_played) == PlayoutResult::waiting);
    assert(recovering.delay_ms() == 60);
    assert(recovering.push(frame(resumed_at)));
    assert(recovering.pull(first_played) == PlayoutResult::waiting);
    assert(recovering.push(frame(resumed_at + 1)) && recovering.push(frame(resumed_at + 2)));
    assert(recovering.pull(first_played) == PlayoutResult::packet);
    assert(first_played.sequence == resumed_at);
  }

  OpusPipeline jitter_receiver(10, 0, 0, OpusProfile::interactive);
  assert(jitter_receiver.receive(std::span(burst[0]).first(92), 20000000));
  assert(jitter_receiver.receive(std::span(burst[2]).first(92), 60000000));
  assert(jitter_receiver.receive(std::span(burst[1]).first(92), 64000000));
  assert(jitter_receiver.receive(std::span(burst[3]).first(92), 80000000));
  assert(jitter_receiver.quality().jitter_ms == 0);
  assert(jitter_receiver.receive(std::span(burst[4]).first(92), 200000000));
  assert(jitter_receiver.quality().buffer_ms == 140);

  OpusJitterBuffer changing_buffer(true);
  changing_buffer.update_target(45.0);
  assert(changing_buffer.delay_ms() == 120);
  for (int i = 0; i < 400; ++i) changing_buffer.update_target(0.0);
  assert(changing_buffer.delay_ms() == 40);

  assert(udp_sender.apply_feedback(0, 0, 90));
  for (unsigned i = 0; i < kOpusFeedbackFrames; ++i)
    assert(udp_sender.capture(pcm, false, packet) == 92);
  // Burst arrivals can raise jitter while every packet still meets playout.
  assert(udp_sender.apply_feedback(0, 45, 90));
  for (unsigned i = 0; i < kOpusFeedbackFrames; ++i)
    assert(udp_sender.capture(pcm, false, packet) == 92);
  assert(udp_sender.apply_feedback(0, 0, 250));
  for (unsigned i = 0; i < kOpusFeedbackFrames; ++i)
    assert(udp_sender.capture(pcm, false, packet) == 72);
  // A higher baseline on a new path is distinct from delay growth on the
  // previous path. Hold the encoder rate until the new feedback warrants a change.
  udp_sender.reset_network_estimate();
  assert(udp_sender.apply_feedback(0, 0, 280));
  for (unsigned i = 0; i < kOpusFeedbackFrames; ++i)
    assert(udp_sender.capture(pcm, false, packet) == 72);
  assert(udp_sender.apply_feedback(10));
  assert(udp_sender.capture(pcm, false, packet) == 52);
  const auto unpadded = opus_packet_unpad(packet.data() + 12, 40);
  assert(unpadded > 0 && unpadded <= 40);
  assert(opus_packet_get_nb_samples(packet.data() + 12, unpadded, kOpusRate) == int(kOpusSamples));

  OpusPipeline good_network(9, 0, 0, OpusProfile::interactive);
  std::size_t largest = 0;
  for (int windows = 0; windows < 5; ++windows) {
    assert(good_network.apply_feedback(0, 1, 20));
    for (unsigned i = 0; i < kOpusFeedbackFrames; ++i)
      largest = good_network.capture(pcm, false, packet);
  }
  assert(largest == 112);

  OpusCodec fec(OpusProfile::interactive);
  assert(fec.set_bitrate(20000) && fec.set_expected_loss(25));
  bool fec_recovered = false;
  for (int tick = 0; tick < 100 && !fec_recovered; ++tick) {
    for (std::size_t i = 0; i < pcm.size(); ++i) {
      const auto time = (tick * 960 + i) / 48000.0;
      pcm[i] = static_cast<std::int16_t>(9000 * std::sin(1256.64 * time) +
                                         1500 * std::sin(3141.59 * time));
    }
    OpusPayload payload{};
    const auto size = fec.encode(pcm, false, payload);
    assert(size == 60);
    const auto frame = std::span(payload).first(size);
    fec_recovered = fec.decode(frame, decoded, true);
    assert(fec.decode(frame, decoded));
  }
  assert(fec_recovered);
}
