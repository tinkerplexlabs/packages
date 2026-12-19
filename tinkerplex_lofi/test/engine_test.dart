import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tinkerplex_lofi/tinkerplex_lofi.dart';

Future<SampleBank> loadBank() =>
    SampleBank.load((name) => File('assets/samples/$name').readAsBytes());

List<double> levels(Uint8List pcm) {
  final data = ByteData.sublistView(pcm);
  return [
    for (var i = 0; i < pcm.length; i += 2)
      data.getInt16(i, Endian.little) / 32768
  ];
}

double rms(Iterable<double> x) =>
    sqrt(x.fold(0.0, (a, b) => a + b * b) / x.length);

void main() {
  group('LofiComposer', () {
    test('stays inside the sampled piano range for hundreds of sections', () {
      for (var seed = 0; seed < 20; seed++) {
        final composer = LofiComposer(Random(seed));
        for (var i = 0; i < 20000; i++) {
          if (i % 64 == 0) composer.requestNewSection();
          for (final e in composer.nextStep()) {
            if (e.instrument != Instrument.piano) continue;
            expect(
                e.midi,
                inInclusiveRange(
                    LofiComposer.lowestNote, LofiComposer.highestNote));
          }
        }
      }
    });

    test('plays a four-note chord on every bar and only there', () {
      final composer = LofiComposer(Random(3));
      for (var i = 0; i < 800; i++) {
        final chord = composer.nextStep().where((e) => e.beats == 4).toList();
        expect(chord, hasLength(i % LofiComposer.stepsPerBar == 0 ? 4 : 0));
        for (var n = 1; n < chord.length; n++) {
          expect(chord[n].midi, greaterThan(chord[n - 1].midi));
        }
      }
    });

    test('snare falls on the third beat and hats on beats', () {
      final composer = LofiComposer(Random(5));
      for (var i = 0; i < 4000; i++) {
        for (final e in composer.nextStep()) {
          if (e.instrument == Instrument.snare) expect(i % 8, 4);
          if (e.instrument == Instrument.hat) expect(i % 2, 0);
        }
      }
    });

    test('a requested section starts at the next bar', () {
      final composer = LofiComposer(Random(1));
      for (var i = 0; i < 3; i++) {
        composer.nextStep();
      }
      composer.requestNewSection();
      for (var i = 3; i < 8; i++) {
        composer.nextStep();
        expect(composer.sectionChanged, isFalse);
      }
      composer.nextStep();
      expect(composer.sectionChanged, isTrue);
    });
  });

  group('LofiRenderer', () {
    test('a seed repeats exactly, whatever the chunk size', () async {
      final bank = await loadBank();
      final whole = LofiRenderer(bank, seed: 7).render(240000);
      final renderer = LofiRenderer(bank, seed: 7);
      final parts = BytesBuilder();
      for (var left = 240000; left > 0;) {
        final n = min(left, 7001);
        parts.add(renderer.render(n));
        left -= n;
      }
      expect(parts.takeBytes(), whole);
      expect(LofiRenderer(bank, seed: 8).render(240000), isNot(whole));
    });

    test('never clips or falls silent over ten minutes', () async {
      final bank = await loadBank();
      final renderer = LofiRenderer(bank, seed: 11);
      for (var i = 0; i < 60; i++) {
        final x = levels(renderer.render(10 * bank.sampleRate));
        expect(x.map((v) => v.abs()).reduce(max), lessThan(0.99));
        expect(rms(x), greaterThan(0.005));
      }
    });

    test('drums and noise can be turned off', () async {
      final bank = await loadBank();
      const quiet = LofiConfig(
          drumsDb: double.negativeInfinity, noiseDb: double.negativeInfinity);
      final full = levels(LofiRenderer(bank, seed: 2).render(480000));
      final bare =
          levels(LofiRenderer(bank, config: quiet, seed: 2).render(480000));
      expect(rms(bare), inExclusiveRange(0, rms(full)));
    });
  });

  test('WAV files survive a round trip', () {
    final pcm = Uint8List.fromList([0, 0, 0, 64, 0, 192]);
    final wav = decodeWav(encodeWav(pcm, sampleRate: 24000, channels: 1));
    expect(wav.sampleRate, 24000);
    expect(wav.samples, [0, 0.5, -0.5]);
    expect(() => decodeWav(Uint8List(50)), throwsFormatException);
  });
}
