/// Musical and mix settings for the lofi engine. The defaults follow LoFi
/// Engine v2.0.0. Immutable and sendable between isolates.
class LofiConfig {
  const LofiConfig({
    this.bpm = 156,
    this.swing = 1,
    this.humanize = const Duration(milliseconds: 8),
    this.noiseDb = -32,
    this.drumsDb = 0,
  })  : assert(bpm > 0),
        assert(swing >= 0 && swing <= 1);

  /// Transport tempo. The drums play half-time, so it feels like half this.
  final double bpm;

  /// 0 plays straight eighths; 1 delays off-beats into a triplet feel.
  final double swing;

  /// Largest random delay added to each note.
  final Duration humanize;

  /// Level of the background pink noise; `double.negativeInfinity` turns it off.
  final double noiseDb;

  /// Drum level relative to the normal mix; `double.negativeInfinity` mutes them.
  final double drumsDb;
}
