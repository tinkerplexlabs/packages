# tinkerplex_lofi

Endless generative lofi music for TinkerPlex apps. Chords, melody and drums are
composed and rendered in Dart on a background isolate, then played through
[flutter_soloud](https://pub.dev/packages/flutter_soloud).

## Use it

```yaml
dependencies:
  tinkerplex_lofi:
    git:
      url: https://github.com/tinkerplexlabs/packages.git
      path: tinkerplex_lofi
      ref: main
```

```dart
final lofi = LofiPlayer(volume: 0.3);

await lofi.play();      // fades in; play() after pause() continues the piece
await lofi.pause();     // fades out
lofi.volume = 0.5;      // 0 to 1
lofi.nextSection();     // new key and chords, about five seconds later
lofi.dispose();
```

`LofiPlayer` is a `ChangeNotifier`, so it works with Provider and
`ListenableBuilder`. Keep one per app, for example in GetIt. `example/` has a small
app; run `flutter create .` there first to add the platform folders.

Good to know:

- It shares the app's SoLoud engine and uses one voice. If the app sets up SoLoud
  itself, do that before `play()`.
- It goes quiet while the app is in the background (`pauseInBackground`).
- The app decides whether music is on and remembers the setting.
- `LofiConfig` changes tempo, swing, drum level and background noise.
- It does not handle audio focus, so it can play over another app's music.
- The web is not supported.

## Listen without an app

```bash
dart run tool/render_wav.dart out.wav 120 1   # file, seconds, seed
```

The same seed always gives the same piece.

## Credits and licenses

The composition rules come from
[LoFi Engine](https://github.com/meel-hd/lofi-engine) by Mehdi El Oualy (MIT). None of
its recordings are used. The piano and drums are CC0 recordings by Versilian Studios.
`LICENSE` covers both, and Flutter adds it to the app's license page by itself.

`tool/build_samples.py` rebuilds `assets/samples` from the original recordings.

### Differences from LoFi Engine

- Swing is audible. LoFi Engine sets it, but its note callbacks ignore the swung time.
- Different piano and drum recordings, with three takes of each drum.
- Drums are filtered lower and the snare and hat are softer, for a calmer sound.
- No rain, city or other ambience tracks.
