import 'dart:math' as math;
import 'dart:typed_data';

/// Builds mouth keyframes from the loudness of 16-bit mono PCM WAV audio.
/// This is loudness-based lip movement, not phoneme/viseme lip-sync.
class MouthCurveBuilder {
  static const double frameSeconds = 1 / 12;

  static List<Map<String, dynamic>> build({
    required Uint8List wav,
    required List<Map<String, dynamic>> ranges,
  }) {
    final data = ByteData.sublistView(wav);
    var offset = 12;
    var sampleRate = 16000;
    var start = -1;
    var length = 0;

    while (offset + 8 <= wav.length) {
      final id = String.fromCharCodes(wav, offset, offset + 4);
      final size = data.getUint32(offset + 4, Endian.little);
      if (id == 'fmt ' && offset + 16 <= wav.length) {
        sampleRate = data.getUint32(offset + 12, Endian.little);
      } else if (id == 'data') {
        start = offset + 8;
        length = math.min(size, wav.length - start);
        break;
      }
      offset += 8 + size + (size.isOdd ? 1 : 0);
    }

    final frame = (sampleRate * frameSeconds).round();
    if (start < 0 || frame <= 0) {
      throw const FormatException('WAV audio data was not found.');
    }

    final total = length ~/ 2;
    final levels = <double>[];
    for (var first = 0; first < total; first += frame) {
      final last = math.min(first + frame, total);
      var sum = 0.0;
      for (var i = first; i < last; i++) {
        final sample = data.getInt16(start + i * 2, Endian.little);
        sum += sample * sample;
      }
      levels.add(math.sqrt(sum / (last - first)));
    }

    bool inRange(double t) => ranges.any(
          (r) => t >= (r['start'] as num) && t < (r['end'] as num),
        );

    // The loud reference comes only from this speaker's own speech.
    final spoken = <double>[
      for (var i = 0; i < levels.length; i++)
        if (inRange((i + 0.5) * frame / sampleRate)) levels[i],
    ]..sort();
    final loud = spoken.isEmpty ? 0.0 : spoken[(spoken.length * 0.9).floor()];

    final points = <Map<String, dynamic>>[];
    var previous = '';
    for (var i = 0; i < levels.length; i++) {
      final ratio = loud > 0 && inRange((i + 0.5) * frame / sampleRate)
          ? levels[i] / loud
          : 0.0;
      final state = ratio < 0.18
          ? 'closed'
          : ratio < 0.75
              ? 'open'
              : 'wide';
      if (state != previous) {
        points.add({'t': i * frame / sampleRate, 'state': state});
        previous = state;
      }
    }
    points.add({'t': total / sampleRate, 'state': 'closed'});
    return points;
  }
}
