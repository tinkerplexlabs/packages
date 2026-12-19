import 'dart:math';

double dbToGain(double db) => pow(10, db / 20).toDouble();

/// Second-order low-pass filter (RBJ cookbook), one channel.
class LowPass {
  LowPass(this._sampleRate, double frequency, {double resonanceDb = 1})
      : _q = dbToGain(resonanceDb) {
    setFrequency(frequency);
  }

  final double _sampleRate, _q;
  double _b0 = 0, _b1 = 0, _a1 = 0, _a2 = 0;
  double _z1 = 0, _z2 = 0;

  void setFrequency(double frequency) {
    final w = 2 * pi * min(frequency, _sampleRate * 0.49) / _sampleRate;
    final alpha = sin(w) / (2 * _q);
    final a0 = 1 + alpha;
    _b1 = (1 - cos(w)) / a0;
    _b0 = _b1 / 2;
    _a1 = -2 * cos(w) / a0;
    _a2 = (1 - alpha) / a0;
  }

  double process(double x) {
    final y = _b0 * x + _z1;
    _z1 = _b1 * x - _a1 * y + _z2;
    _z2 = _b0 * x - _a2 * y;
    return y;
  }
}

/// Pink noise by Paul Kellet's economy method, roughly -1..1.
class PinkNoise {
  PinkNoise(this._random);

  final Random _random;
  double _b0 = 0, _b1 = 0, _b2 = 0;

  double next() {
    final white = _random.nextDouble() * 2 - 1;
    _b0 = 0.99765 * _b0 + white * 0.0990460;
    _b1 = 0.96300 * _b1 + white * 0.2965164;
    _b2 = 0.57000 * _b2 + white * 1.0526913;
    return (_b0 + _b1 + _b2 + white * 0.1848) * 0.2;
  }
}

/// Gentle stereo-linked compressor.
class Compressor {
  Compressor(double sampleRate,
      {this.thresholdDb = -6,
      this.ratio = 3,
      double attack = 0.5,
      double release = 0.1})
      : _attack = 1 - exp(-1 / (attack * sampleRate)),
        _release = 1 - exp(-1 / (release * sampleRate)),
        _threshold = dbToGain(thresholdDb);

  final double thresholdDb, ratio;
  final double _attack, _release, _threshold;
  double _envelope = 0;

  /// Gain to apply to a frame whose louder channel is [peak].
  double gainFor(double peak) {
    _envelope += (peak - _envelope) * (peak > _envelope ? _attack : _release);
    if (_envelope <= _threshold) return 1;
    return pow(_envelope / _threshold, 1 / ratio - 1).toDouble();
  }
}

/// Leaves quiet signals alone and bends anything above 0.7 so that it can
/// never pass 1.
double softClip(double x) {
  const knee = 0.7;
  final a = x.abs();
  if (a <= knee) return x;
  final over = (a - knee) / (1 - knee);
  final y = knee + (1 - knee) * over / (1 + over);
  return x < 0 ? -y : y;
}
