import 'dart:math';
import 'dart:typed_data';

import 'composer.dart';
import 'dsp.dart';
import 'lofi_config.dart';
import 'sample_bank.dart';

class _Voice {
  _Voice(this.instrument, this.data, this.speed, this.left, this.right,
      this.delay, this.releaseAt, this.releaseStep);

  final Instrument instrument;
  final Float32List data;
  final double speed, left, right;

  /// Frames until it starts, then frames until it releases (-1 for never).
  int delay, releaseAt;
  final double releaseStep;
  double position = 0, envelope = 1;
}

/// Turns [LofiComposer] notes into stereo 16-bit PCM.
///
/// Call [render] repeatedly; the pieces join without gaps. Runs far faster
/// than real time, but still belongs off the UI isolate.
class LofiRenderer {
  /// The same [seed] always renders the same audio.
  factory LofiRenderer(SampleBank bank,
          {LofiConfig config = const LofiConfig(), int? seed}) =>
      LofiRenderer._(bank, config, Random(seed), LofiComposer(Random(seed)));

  LofiRenderer._(this.bank, this.config, this._random, this.composer)
      : _noiseL = PinkNoise(_random),
        _noiseR = PinkNoise(_random),
        _stepFrames = 60 / config.bpm / 2 * bank.sampleRate,
        _noiseGain = dbToGain(config.noiseDb),
        _drumGain = dbToGain(config.drumsDb);

  static const channels = 2;

  static const _releaseSeconds = 0.25;
  static const _blockFrames = 64;

  /// Cutoff of the whole mix at the start, and the sweep at section changes.
  static const _openHz = 2000.0, _closedHz = 300.0, _reopenedHz = 1200.0;
  static const _sweepSeconds = 2.0;

  final SampleBank bank;
  final LofiConfig config;
  final LofiComposer composer;
  final Random _random;
  final PinkNoise _noiseL, _noiseR;
  final double _stepFrames, _noiseGain, _drumGain;
  final List<_Voice> _voices = [];

  late final double _rate = bank.sampleRate.toDouble();
  late final _pianoL = LowPass(_rate, 1000), _pianoR = LowPass(_rate, 1000);

  // These recordings are brighter than the original's, so they are filtered
  // lower: the kick is a soft thump without a knock, the snare a muted tap.
  late final _kickL = LowPass(_rate, 200), _kickR = LowPass(_rate, 200);
  late final _snareL = LowPass(_rate, 900), _snareR = LowPass(_rate, 900);
  late final _hatL = LowPass(_rate, 1200), _hatR = LowPass(_rate, 1200);
  late final _masterL = LowPass(_rate, _openHz);
  late final _masterR = LowPass(_rate, _openHz);
  late final _compressor = Compressor(_rate);

  int _frame = 0;
  int _step = 0;
  int _sweepStart = -1;

  int get sampleRate => bank.sampleRate;

  /// Renders the next [frames] frames as interleaved little-endian PCM.
  Uint8List render(int frames) {
    final out = ByteData(frames * channels * 2);
    for (var done = 0; done < frames;) {
      // Stop at the next step so that its notes start on the exact frame.
      var nextStep = (_step * _stepFrames).round();
      if (nextStep == _frame) {
        _startStep();
        nextStep = (_step * _stepFrames).round();
      }
      final n =
          min(min(_blockFrames, frames - done), max(1, nextStep - _frame));
      _renderBlock(out, done, n);
      done += n;
      _frame += n;
    }
    return out.buffer.asUint8List();
  }

  void _startStep() {
    // Off-beat eighths move late by up to a third of a step: triplet swing.
    final swing = _step.isOdd ? config.swing * _stepFrames / 3 : 0.0;
    final jitter = config.humanize.inMicroseconds / 1e6 * _rate;
    for (final event in composer.nextStep()) {
      final delay = (swing + _random.nextDouble() * jitter).round();
      if (event.instrument == Instrument.piano) {
        _addPiano(event, delay);
      } else if (_drumGain > 0) {
        _addDrum(event.instrument, delay);
      }
    }
    if (composer.sectionChanged) _sweepStart = _frame;
    _step++;
  }

  // Levels below follow the balance between instruments in LoFi Engine, with
  // the snare and hat a little softer.

  void _addPiano(NoteEvent event, int delay) {
    final source = bank.nearestPiano(event.midi);
    final gain = 0.16 * (0.85 + _random.nextDouble() * 0.15);
    // Low notes slightly left, high notes slightly right, as at a piano.
    final pan = ((event.midi - 72) / 30).clamp(-1.0, 1.0) * 0.25;
    _voices.add(_Voice(
      Instrument.piano,
      bank.piano[source]!,
      pow(2, (event.midi - source) / 12).toDouble(),
      gain * (1 - pan),
      gain * (1 + pan),
      delay,
      (event.beats * 2 * _stepFrames).round(),
      1 / (_releaseSeconds * _rate),
    ));
  }

  void _addDrum(Instrument drum, int delay) {
    final (takes, level, pan) = switch (drum) {
      Instrument.kick => (bank.kick, 0.85, 0.0),
      Instrument.snare => (bank.snare, 0.6, -0.08),
      _ => (bank.hat, 0.11, 0.2),
    };
    final gain = _drumGain * level * (0.8 + _random.nextDouble() * 0.2);
    _voices.add(_Voice(drum, takes[_random.nextInt(takes.length)], 1,
        gain * (1 - pan), gain * (1 + pan), delay, -1, 0));
  }

  final _bus = List.generate(8, (_) => Float64List(_blockFrames));

  void _renderBlock(ByteData out, int offset, int n) {
    for (final bus in _bus) {
      bus.fillRange(0, n, 0);
    }
    for (final voice in _voices) {
      _mixVoice(voice, n);
    }
    _voices
        .removeWhere((v) => v.envelope <= 0 || v.position >= v.data.length - 1);

    _updateSweep();
    for (var i = 0; i < n; i++) {
      var l = _pianoL.process(_bus[0][i]) +
          _kickL.process(_bus[2][i]) +
          _snareL.process(_bus[4][i]) +
          _hatL.process(_bus[6][i]) +
          _noiseL.next() * _noiseGain;
      var r = _pianoR.process(_bus[1][i]) +
          _kickR.process(_bus[3][i]) +
          _snareR.process(_bus[5][i]) +
          _hatR.process(_bus[7][i]) +
          _noiseR.next() * _noiseGain;
      final gain = _compressor.gainFor(max(l.abs(), r.abs()));
      l = softClip(_masterL.process(l * gain));
      r = softClip(_masterR.process(r * gain));
      final at = (offset + i) * 4;
      out.setInt16(at, (l * 32767).round(), Endian.little);
      out.setInt16(at + 2, (r * 32767).round(), Endian.little);
    }
  }

  void _mixVoice(_Voice v, int n) {
    final left = _bus[v.instrument.index * 2];
    final right = _bus[v.instrument.index * 2 + 1];
    final data = v.data;
    var i = 0;
    if (v.delay > 0) {
      i = min(v.delay, n);
      v.delay -= i;
    }
    for (; i < n; i++) {
      final whole = v.position.toInt();
      if (whole >= data.length - 1) return;
      final fraction = v.position - whole;
      final s = (data[whole] + (data[whole + 1] - data[whole]) * fraction) *
          v.envelope;
      left[i] += s * v.left;
      right[i] += s * v.right;
      v.position += v.speed;
      if (v.releaseAt > 0) {
        v.releaseAt--;
      } else if (v.releaseAt == 0) {
        v.envelope -= v.releaseStep;
        if (v.envelope <= 0) return;
      }
    }
  }

  /// Section changes muffle the mix over two seconds, then open it again.
  void _updateSweep() {
    if (_sweepStart < 0) return;
    final t = (_frame - _sweepStart) / _rate / _sweepSeconds;
    if (t == 0) _sweepFrom = _cutoff;
    if (t < 1) {
      _cutoff = _sweepFrom + (_closedHz - _sweepFrom) * t;
    } else if (t < 2) {
      _cutoff = _closedHz + (_reopenedHz - _closedHz) * (t - 1);
    } else {
      _cutoff = _reopenedHz;
      _sweepStart = -1;
    }
    _masterL.setFrequency(_cutoff);
    _masterR.setFrequency(_cutoff);
  }

  double _cutoff = _openHz, _sweepFrom = _openHz;
}
