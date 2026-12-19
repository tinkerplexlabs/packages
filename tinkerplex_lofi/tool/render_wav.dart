// Renders the engine to a WAV file, for listening without an app:
//   dart run tool/render_wav.dart [out.wav] [seconds] [seed]
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:tinkerplex_lofi/src/engine/renderer.dart';
import 'package:tinkerplex_lofi/src/engine/sample_bank.dart';
import 'package:tinkerplex_lofi/src/engine/wav.dart';

Future<void> main(List<String> args) async {
  final out = args.isNotEmpty ? args[0] : 'lofi.render.wav';
  final seconds = args.length > 1 ? int.parse(args[1]) : 120;
  final seed = args.length > 2 ? int.parse(args[2]) : null;

  final samples = Platform.script.resolve('../assets/samples/');
  final bank = await SampleBank.load(
      (name) => File.fromUri(samples.resolve(name)).readAsBytes());
  final renderer = LofiRenderer(bank, seed: seed);

  final watch = Stopwatch()..start();
  final pcm = renderer.render(seconds * bank.sampleRate);
  final ms = watch.elapsedMilliseconds;
  await File(out).writeAsBytes(encodeWav(pcm,
      sampleRate: bank.sampleRate, channels: LofiRenderer.channels));
  print('$out: ${seconds}s rendered in ${ms}ms '
      '(${(seconds * 1000 / ms).round()}x real time)');
}
