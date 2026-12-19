import 'dart:typed_data';

import 'wav.dart';

/// The recorded notes and drum hits the renderer plays.
class SampleBank {
  SampleBank._(this.sampleRate, this.piano, this.kick, this.snare, this.hat);

  static const _pianoNotes = [
    49, 53, 57, 61, 65, 69, 73, 77, 81, 85, 89, 93, 97, 101, //
  ];
  static const _variants = 3;

  /// File names [load] asks for.
  static final List<String> fileNames = [
    for (final note in _pianoNotes) 'piano_$note.wav',
    for (final drum in ['kick', 'snare', 'hat'])
      for (var i = 1; i <= _variants; i++) '${drum}_$i.wav',
  ];

  /// Loads every file through [read], which returns the bytes for a name.
  static Future<SampleBank> load(
      Future<Uint8List> Function(String name) read) async {
    final files = <String, Uint8List>{};
    for (final name in fileNames) {
      files[name] = await read(name);
    }
    return SampleBank.fromFiles(files);
  }

  factory SampleBank.fromFiles(Map<String, Uint8List> files) {
    int? rate;
    Float32List decode(String name) {
      final bytes = files[name];
      if (bytes == null) throw ArgumentError('Missing sample $name');
      final wav = decodeWav(bytes);
      if ((rate ??= wav.sampleRate) != wav.sampleRate) {
        throw FormatException('$name has a different sample rate');
      }
      return wav.samples;
    }

    List<Float32List> drum(String name) =>
        [for (var i = 1; i <= _variants; i++) decode('${name}_$i.wav')];

    final piano = {for (final n in _pianoNotes) n: decode('piano_$n.wav')};
    final kick = drum('kick'), snare = drum('snare'), hat = drum('hat');
    return SampleBank._(rate!, piano, kick, snare, hat);
  }

  final int sampleRate;

  /// Piano recordings by MIDI note.
  final Map<int, Float32List> piano;

  /// Alternative takes of each drum.
  final List<Float32List> kick, snare, hat;

  /// The recorded piano note closest to [midi].
  int nearestPiano(int midi) =>
      piano.keys.reduce((a, b) => (b - midi).abs() < (a - midi).abs() ? b : a);
}
