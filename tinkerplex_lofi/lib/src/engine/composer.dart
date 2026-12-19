// Ported from LoFi Engine (https://github.com/meel-hd/lofi-engine),
// MIT License, Copyright (c) 2025 Mehdi El Oualy. See LICENSE.

import 'dart:math';

/// A sound the composer can ask for.
enum Instrument { piano, kick, snare, hat }

/// One note, to be played at the start of the step that returned it.
class NoteEvent {
  const NoteEvent(this.instrument, {this.midi = 60, this.beats = 0});

  final Instrument instrument;

  /// MIDI pitch; meaningful for [Instrument.piano] only.
  final int midi;

  /// Length in quarter notes before release; 0 plays the whole sample.
  final double beats;
}

class _Chord {
  const _Chord(this.semitones, this.intervals, this.next);

  /// Distance of the chord root above the key.
  final int semitones;
  final List<int> intervals;

  /// Indexes of the chords that may follow this one.
  final List<int> next;
}

const _chords = [
  _Chord(0, [0, 4, 7, 11, 14, 17, 21], [1, 2, 3, 4, 5, 6]), // I
  _Chord(2, [0, 3, 7, 10, 14, 17, 21], [2, 4, 6]), // ii
  _Chord(4, [0, 3, 7, 10, 13, 17, 20], [3, 5]), // iii
  _Chord(5, [0, 4, 7, 11, 14, 18, 21], [1, 4]), // IV
  _Chord(7, [0, 4, 7, 10, 14, 17, 21], [0, 2, 5]), // V
  _Chord(9, [0, 3, 7, 10, 14, 17, 20], [1, 3]), // vi
  _Chord(11, [0, 3, 6, 10, 13, 17, 20], [0, 2]), // vii
];

/// Two octaves of major scale, from the fifth below the root to the one above.
const _scale = [-5, -3, -1, 0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19];

/// Chance of the melody moving by 0, 1, 2... scale steps.
const _stepWeights = [0.10, 0.30, 0.20, 0.15, 0.15, 0.025, 0.025];

const _sectionLengths = [16, 20, 24, 28, 32, 48];

/// Writes the music: call [nextStep] once per eighth note.
///
/// Pure logic with no audio or timing, so a seeded [Random] gives the same
/// piece every time.
class LofiComposer {
  LofiComposer(this._random) {
    _newProgression();
  }

  /// Lowest and highest piano pitch the composer can produce.
  static const lowestNote = 48, highestNote = 102;

  static const stepsPerBar = 8;

  final Random _random;

  int _step = 0;
  int _key = 0;
  List<_Chord> _progression = const [];
  int _progress = 0;
  int _scalePos = 0;

  bool _kickOff = false, _snareOff = false, _hatOff = false, _melodyOff = false;
  double _melodyDensity = 0.33;

  int _barCount = 0;
  int _sectionBars = 32;
  bool _sectionRequested = false;

  /// True when the step just returned began a new section (new key and chords).
  bool get sectionChanged => _sectionChanged;
  bool _sectionChanged = false;

  /// Semitones above C of the current key.
  int get key => _key;

  /// Start a new section at the next bar instead of waiting for this one to end.
  void requestNewSection() => _sectionRequested = true;

  bool _chance(double p) => _random.nextDouble() < p;

  List<NoteEvent> nextStep() {
    final events = <NoteEvent>[];
    _sectionChanged = false;
    final inBar = _step % stepsPerBar;
    final inTwoBars = _step % (2 * stepsPerBar);

    if (inBar == 0) _playChord(events);
    _playMelody(events);

    if (!_kickOff) {
      final main = inTwoBars == 0 || inTwoBars == 7 || inTwoBars == 8;
      if (main && _chance(0.9) || inTwoBars == 10 && _chance(0.1)) {
        events.add(const NoteEvent(Instrument.kick));
      }
    }
    if (inBar == 4 && !_snareOff && _chance(0.8)) {
      events.add(const NoteEvent(Instrument.snare));
    }
    if (inBar.isEven && !_hatOff && _chance(0.8)) {
      events.add(const NoteEvent(Instrument.hat));
    }
    _step++;
    return events;
  }

  void _playChord(List<NoteEvent> events) {
    final chord = _progression[_progress];
    final root = 48 + _key + chord.semitones;
    // Root, then the third, fifth and seventh in random order, each raised by
    // octaves until it sits above the one before.
    final upper = chord.intervals.sublist(1, 4)..shuffle(_random);
    for (var i = 1; i < upper.length; i++) {
      while (upper[i] < upper[i - 1]) {
        upper[i] += 12;
      }
    }
    for (final interval in [0, ...upper]) {
      events.add(NoteEvent(Instrument.piano, midi: root + interval, beats: 4));
    }
    _advanceChord();
  }

  void _advanceChord() {
    if (_progress == 0 || _progress == 4) {
      _kickOff = _chance(0.15);
      _snareOff = _chance(0.2);
      _hatOff = _chance(0.25);
      if (_progress == 0) {
        _melodyDensity = 0.2 + _random.nextDouble() * 0.3;
        _melodyOff = _chance(0.25);
      }
    }
    _progress = (_progress + 1) % _progression.length;

    _barCount++;
    if (_barCount >= _sectionBars || _sectionRequested) {
      _barCount = 0;
      _sectionRequested = false;
      _sectionBars = _sectionLengths[_random.nextInt(_sectionLengths.length)];
      _newSection();
    }
  }

  void _newSection() {
    _sectionChanged = true;
    _newProgression();
    _melodyDensity = 0.2 + _random.nextDouble() * 0.5;
    _kickOff = _chance(0.13);
    _snareOff = _chance(0.17);
    _hatOff = _chance(0.22);
    _melodyOff = _chance(0.25);
  }

  void _newProgression() {
    _key = _random.nextInt(12);
    var chord = _chords[_random.nextInt(_chords.length)];
    _progression = List.generate(8, (_) {
      final current = chord;
      chord = _chords[current.next[_random.nextInt(current.next.length)]];
      return current;
    });
    _progress = 0;
    _scalePos = _random.nextInt(_scale.length);
  }

  void _playMelody(List<NoteEvent> events) {
    if (_melodyOff || !_chance(_melodyDensity)) return;

    final down = min(_scalePos, 7) + 1;
    final up = min(_scale.length - _scalePos, 7);
    final descend = down > 1 && (up <= 1 || _random.nextBool());
    final reach = min(descend ? down : up, _stepWeights.length);

    var total = 0.0;
    for (var i = 0; i < reach; i++) {
      total += _stepWeights[i];
    }
    var pick = _random.nextDouble() * total;
    var distance = 0;
    while (distance < reach - 1 && pick > _stepWeights[distance]) {
      pick -= _stepWeights[distance++];
    }
    _scalePos += descend ? -distance : distance;
    events.add(NoteEvent(Instrument.piano,
        midi: 72 + _key + _scale[_scalePos], beats: 2));
  }
}
