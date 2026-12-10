import 'package:connect_mobile/calling/call_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a native quality measurement produces a coarse report', () {
    final quality = CallQuality.fromJson({
      'network': 'mobile',
      'path': 'turn',
      'rtt_ms': 137,
      'jitter_ms': 23,
      'loss_tenths': 26,
      'mos_tenths': 38,
    });
    expect(quality?.report, {
      'network': 'mobile',
      'path': 'turn',
      'rtt_ms': 150,
      'jitter_ms': 20,
      'loss_percent': 5,
      'mos_tenths': 40,
    });
  });
}
