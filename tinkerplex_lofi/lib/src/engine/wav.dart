import 'dart:typed_data';

/// Decodes a 16-bit PCM WAV file. Only the first channel is read.
({int sampleRate, Float32List samples}) decodeWav(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes, at, at + 4);
  if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const FormatException('Not a WAV file');
  }
  var channels = 0, sampleRate = 0;
  for (var at = 12; at + 8 <= bytes.length;) {
    final size = data.getUint32(at + 4, Endian.little);
    final body = at + 8;
    if (tag(at) == 'fmt ') {
      channels = data.getUint16(body + 2, Endian.little);
      sampleRate = data.getUint32(body + 4, Endian.little);
      if (data.getUint16(body + 14, Endian.little) != 16) {
        throw const FormatException('Only 16-bit PCM WAV is supported');
      }
    } else if (tag(at) == 'data') {
      if (channels == 0) throw const FormatException('WAV data before format');
      final end = body + size <= bytes.length ? size : bytes.length - body;
      final frame = channels * 2;
      final samples = Float32List(end ~/ frame);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = data.getInt16(body + i * frame, Endian.little) / 32768;
      }
      return (sampleRate: sampleRate, samples: samples);
    }
    at = body + size + (size & 1);
  }
  throw const FormatException('WAV file has no audio data');
}

/// Wraps interleaved 16-bit little-endian PCM in a WAV header.
Uint8List encodeWav(Uint8List pcm,
    {required int sampleRate, required int channels}) {
  final header = ByteData(44);
  void tag(int at, String text) {
    for (var i = 0; i < 4; i++) {
      header.setUint8(at + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * channels * 2, Endian.little);
  header.setUint16(32, channels * 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(pcm))
      .takeBytes();
}
