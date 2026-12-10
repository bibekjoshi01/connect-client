import 'package:flutter/services.dart';

class CallQuality {
  const CallQuality({
    required this.network,
    required this.path,
    this.rttMs,
    required this.jitterMs,
    required this.lossTenths,
    this.mosTenths,
  });

  final String network, path;
  final int? rttMs, mosTenths;
  final int jitterMs, lossTenths;

  static CallQuality? fromJson(Object? value) {
    if (value is! Map) return null;
    final network = value['network'], path = value['path'];
    final rtt = value['rtt_ms'], jitter = value['jitter_ms'];
    final loss = value['loss_tenths'], mos = value['mos_tenths'];
    if (network is! String ||
        !{'wifi', 'mobile', 'other'}.contains(network) ||
        path is! String ||
        !{'websocket', 'udp', 'turn', 'mixed'}.contains(path) ||
        (rtt != null && (rtt is! int || rtt < 0 || rtt > 4000)) ||
        jitter is! int ||
        jitter < 0 ||
        jitter > 1000 ||
        loss is! int ||
        loss < 0 ||
        loss > 1000 ||
        (mos != null && (mos is! int || mos < 10 || mos > 45))) {
      return null;
    }
    return CallQuality(
      network: network,
      path: path,
      rttMs: rtt as int?,
      jitterMs: jitter,
      lossTenths: loss,
      mosTenths: mos as int?,
    );
  }

  // The upload schema intentionally has no account, call or device fields.
  Map<String, Object?> get report => {
    'network': network,
    'path': path,
    'rtt_ms': rttMs == null ? null : _bucket(rttMs!, 50, 2000),
    'jitter_ms': _bucket(jitterMs, 10, 400),
    'loss_percent': _bucket((lossTenths / 10).round(), 5, 100),
    'mos_tenths': mosTenths == null ? null : _bucket(mosTenths!, 5, 45),
  };

  static int _bucket(int value, int step, int ceiling) =>
      ((value / step).round() * step).clamp(0, ceiling);
}

class CallQualityPreferences {
  const CallQualityPreferences();
  static const _channel = MethodChannel('connect/preferences');

  Future<bool> read() async {
    try {
      return await _channel.invokeMethod<bool>('shareCallQuality') == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> write(bool value) async =>
      await _channel.invokeMethod<bool>('setShareCallQuality', value) == true;
}
