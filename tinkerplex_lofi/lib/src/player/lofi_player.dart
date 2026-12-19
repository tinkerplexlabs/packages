import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../engine/lofi_config.dart';
import '../engine/sample_bank.dart';
import '../engine/wav.dart';
import 'lofi_worker.dart';

/// Plays endless generated lofi through the app's shared SoLoud engine.
///
/// ```dart
/// final lofi = LofiPlayer(volume: 0.3);
/// await lofi.play();
/// ```
///
/// Uses one SoLoud voice. Starts SoLoud if the app hasn't, and never shuts it
/// down. If the app restarts SoLoud, the music starts again by itself.
/// Not available on the web, which has no isolates.
class LofiPlayer extends ChangeNotifier with WidgetsBindingObserver {
  LofiPlayer({
    this.config = const LofiConfig(),
    double volume = 0.4,
    this.pauseInBackground = true,
    this.seed,
  }) : _volume = volume.clamp(0.0, 1.0) {
    WidgetsBinding.instance.addObserver(this);
  }

  final LofiConfig config;

  /// Silence the music while the app is not visible.
  final bool pauseInBackground;

  /// Fixes the piece that plays; leave null for a new one each time.
  final int? seed;

  static const _asset = 'packages/tinkerplex_lofi/assets/samples/';

  /// How much music is kept rendered ahead, so a busy UI can't cause gaps.
  static const _leadSeconds = 4.0;
  static const _pumpInterval = Duration(milliseconds: 500);
  static const _volumeFade = Duration(milliseconds: 150);
  static const _backgroundFade = Duration(milliseconds: 200);

  final SoLoud _soloud = SoLoud.instance;

  double _volume;
  bool _wanted = false;
  bool _inBackground = false;
  bool _disposed = false;

  _Session? _session;
  Timer? _pump;
  bool _pumping = false;
  Future<void> _queue = Future.value();

  /// Whether music is on. Stays true while the app is in the background.
  bool get isPlaying => _wanted;

  double get volume => _volume;

  set volume(double value) {
    _volume = value.clamp(0.0, 1.0);
    final session = _session;
    if (session != null && session.audible && _alive(session)) {
      _soloud.fadeVolume(session.handle, _volume, _volumeFade);
    }
    notifyListeners();
  }

  /// Starts the music, or continues it after [pause].
  ///
  /// Throws if the audio engine can't start; [isPlaying] is then false.
  Future<void> play({Duration fadeIn = const Duration(seconds: 2)}) {
    _setWanted(true);
    return _sync(fadeIn);
  }

  /// Fades out and holds the music where it is.
  Future<void> pause({Duration fadeOut = const Duration(milliseconds: 800)}) {
    _setWanted(false);
    return _sync(fadeOut);
  }

  /// Moves on to a new key and chords. Heard once the music already rendered
  /// has played, about five seconds later.
  void nextSection() => _session?.worker.requestNewSection();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!pauseInBackground) return;
    final background = switch (state) {
      AppLifecycleState.resumed => false,
      AppLifecycleState.inactive => _inBackground,
      _ => true,
    };
    if (background == _inBackground) return;
    _inBackground = background;
    if (_wanted) {
      _sync(background ? _backgroundFade : const Duration(seconds: 1))
          .catchError((Object e) => debugPrint('[lofi] $e'));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wanted = false;
    WidgetsBinding.instance.removeObserver(this);
    _pump?.cancel();
    _queue = _queue.then((_) => _endSession());
    super.dispose();
  }

  void _setWanted(bool value) {
    if (_disposed) throw StateError('LofiPlayer was disposed');
    if (_wanted == value) return;
    _wanted = value;
    notifyListeners();
  }

  /// Brings the sound in line with what is wanted now. Runs one at a time, so
  /// quick play/pause taps settle on the last one.
  Future<void> _sync(Duration fade) {
    final result = _queue.then((_) => _apply(fade));
    _queue = result.catchError((_) {});
    return result;
  }

  Future<void> _apply(Duration fade) async {
    if (_disposed) return;
    final on = _wanted && !_inBackground;
    var session = _session;
    if (!on) {
      _pump?.cancel();
      if (session != null && session.audible && _alive(session)) {
        session.audible = false;
        _soloud
          ..fadeVolume(session.handle, 0, fade)
          ..schedulePause(session.handle, fade);
      }
      return;
    }
    try {
      if (session != null && !_alive(session)) {
        await _endSession();
        session = null;
      }
      session ??= await _startSession();
      if (_disposed) return;
      if (!session.audible) {
        session.audible = true;
        _soloud
          ..setPause(session.handle, false)
          ..fadeVolume(session.handle, _volume, fade);
      }
      _pump?.cancel();
      _pump = Timer.periodic(_pumpInterval, (_) => _tick());
    } catch (_) {
      await _endSession();
      if (!_disposed) _setWanted(false);
      rethrow;
    }
  }

  Future<_Session> _startSession() async {
    if (!_soloud.isInitialized) await _soloud.init();
    final files = <String, Uint8List>{};
    for (final name in SampleBank.fileNames) {
      files[name] =
          Uint8List.sublistView(await rootBundle.load('$_asset$name'));
    }
    final rate = decodeWav(files.values.first).sampleRate;
    final worker = await LofiWorker.start(files, config, seed);
    AudioSource? source;
    try {
      source = _soloud.setBufferStream(
        maxBufferSizeDuration: const Duration(seconds: 30),
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: 0.5,
        sampleRate: rate,
        channels: Channels.stereo,
        format: BufferType.s16le,
      );
      _soloud.addAudioDataStream(source, await worker.render(rate));
      final handle = await _soloud.play(source, volume: 0, paused: true);
      if (!_soloud.getIsValidVoiceHandle(handle)) {
        throw StateError('SoLoud has no free voice for the music');
      }
      // Busy sound effects must not push the music out.
      _soloud.setProtectVoice(handle, true);
      return _session = _Session(worker, source, handle, rate)..sent = rate;
    } catch (_) {
      worker.stop();
      if (source != null) await _disposeSource(source);
      rethrow;
    }
  }

  bool _alive(_Session session) =>
      _soloud.isInitialized && _soloud.getIsValidVoiceHandle(session.handle);

  /// Keeps the stream [_leadSeconds] ahead of what has been heard.
  Future<void> _tick() async {
    final session = _session;
    if (session == null || _pumping) return;
    _pumping = true;
    try {
      while (session.audible && identical(session, _session)) {
        if (!_alive(session)) {
          // The app restarted SoLoud underneath us: begin again.
          _pump?.cancel();
          unawaited(_sync(const Duration(seconds: 1))
              .catchError((Object e) => debugPrint('[lofi] $e')));
          return;
        }
        final played =
            _soloud.getStreamTimeConsumed(session.source).inMicroseconds / 1e6;
        if (session.sent / session.rate - played >= _leadSeconds) return;
        // A chunk that arrives after a pause is kept for later, because adding
        // data can make SoLoud resume a paused stream.
        final chunk = session.held ?? await session.worker.render(session.rate);
        session.held = chunk;
        if (!session.audible || !identical(session, _session)) return;
        if (!_alive(session)) continue;
        _soloud.addAudioDataStream(session.source, chunk);
        session
          ..held = null
          ..sent += session.rate;
      }
    } catch (e) {
      if (identical(session, _session)) debugPrint('[lofi] $e');
    } finally {
      _pumping = false;
    }
  }

  Future<void> _endSession() async {
    _pump?.cancel();
    final session = _session;
    _session = null;
    if (session == null) return;
    session
      ..audible = false
      ..worker.stop();
    await _disposeSource(session.source);
  }

  Future<void> _disposeSource(AudioSource source) async {
    try {
      await _soloud.disposeSource(source);
    } catch (_) {
      // SoLoud was shut down, which already freed it.
    }
  }
}

class _Session {
  _Session(this.worker, this.source, this.handle, this.rate);

  final LofiWorker worker;
  final AudioSource source;
  final SoundHandle handle;
  final int rate;

  /// Frames handed to SoLoud so far.
  int sent = 0;
  Uint8List? held;
  bool audible = false;
}
