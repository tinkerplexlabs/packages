import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../engine/lofi_config.dart';
import '../engine/renderer.dart';
import '../engine/sample_bank.dart';

typedef _Setup = ({
  SendPort reply,
  Map<String, Uint8List> files,
  LofiConfig config,
  int? seed,
});

/// Runs a [LofiRenderer] on its own isolate.
class LofiWorker {
  LofiWorker._(this._isolate, this._replies, this._requests, this._events);

  final Isolate _isolate;
  final ReceivePort _replies;
  final SendPort _requests;
  final StreamIterator<Object?> _events;

  static Future<LofiWorker> start(
      Map<String, Uint8List> files, LofiConfig config, int? seed) async {
    final replies = ReceivePort();
    final events = StreamIterator<Object?>(replies);
    try {
      final isolate = await Isolate.spawn(
        _run,
        (reply: replies.sendPort, files: files, config: config, seed: seed),
        onError: replies.sendPort,
        onExit: replies.sendPort,
        debugName: 'lofi',
      );
      final requests = await _next(events) as SendPort;
      return LofiWorker._(isolate, replies, requests, events);
    } catch (_) {
      replies.close();
      rethrow;
    }
  }

  static Future<Object> _next(StreamIterator<Object?> events) async {
    if (!await events.moveNext()) throw StateError('Lofi worker was stopped');
    final event = events.current;
    if (event is SendPort || event is TransferableTypedData) return event!;
    throw StateError('Lofi worker failed: $event');
  }

  /// Renders the next [frames] frames. Wait for each call before the next.
  Future<Uint8List> render(int frames) async {
    _requests.send(frames);
    final data = await _next(_events) as TransferableTypedData;
    return data.materialize().asUint8List();
  }

  void requestNewSection() => _requests.send(null);

  void stop() {
    _isolate.kill(priority: Isolate.immediate);
    _replies.close();
  }

  static void _run(_Setup setup) {
    final renderer = LofiRenderer(SampleBank.fromFiles(setup.files),
        config: setup.config, seed: setup.seed);
    final requests = ReceivePort();
    setup.reply.send(requests.sendPort);
    requests.listen((frames) {
      if (frames is int) {
        setup.reply
            .send(TransferableTypedData.fromList([renderer.render(frames)]));
      } else {
        renderer.composer.requestNewSection();
      }
    });
  }
}
