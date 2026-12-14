import 'dart:math' as math;

/// Smoothed transfer speed and time remaining.
///
/// Feed it the running byte count; it keeps an exponential moving average so
/// the big speed readout is steady instead of jumping every frame.
class SpeedMeter {
  SpeedMeter({this.smoothing = 0.3});

  /// Weight of the newest sample (0..1). Lower is smoother.
  final double smoothing;

  final _clock = Stopwatch()..start();
  int _lastBytes = 0;
  int _lastMicros = 0;
  double _rate = 0;

  /// Bytes per second.
  double get bytesPerSecond => _rate;

  /// Average speed since the meter started, in bytes per second.
  double averageFor(int bytes) {
    final s = _clock.elapsedMicroseconds / 1e6;
    return s <= 0 ? 0 : bytes / s;
  }

  void sample(int totalBytes) {
    final now = _clock.elapsedMicroseconds;
    final dt = (now - _lastMicros) / 1e6;
    if (dt < 0.2) return; // too soon to be meaningful
    final instant = (totalBytes - _lastBytes) / dt;
    _rate = _rate == 0 ? instant : _rate + smoothing * (instant - _rate);
    _lastBytes = totalBytes;
    _lastMicros = now;
  }

  /// Starts over from [bytes], so a resumed transfer's head start does not
  /// read as a burst of speed.
  void restart(int bytes) {
    _rate = 0;
    _lastBytes = bytes;
    _lastMicros = _clock.elapsedMicroseconds;
  }

  Duration? remaining(int done, int total) {
    if (_rate <= 0 || done >= total) return null;
    return Duration(seconds: ((total - done) / _rate).ceil());
  }
}

/// `1536` becomes `1.5 KB`. Decimal units, as drive makers and Windows
/// Explorer's transfer dialog use for speeds.
String formatBytes(num bytes, {int decimals = 1}) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  if (bytes < 1000) return '${bytes.round()} B';
  final i = math.min((math.log(bytes) / math.log(1000)).floor(), units.length - 1);
  final v = bytes / math.pow(1000, i);
  return '${v.toStringAsFixed(decimals)} ${units[i]}';
}
