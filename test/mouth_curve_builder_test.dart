import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/cartoon/mouth_curve_builder.dart';

void main() {
  test('mouth opens only for loud audio inside the speaker range', () {
    const samples = 48000;
    final wav = Uint8List(44 + samples * 2);
    final data = ByteData.sublistView(wav);
    void tag(int at, String value) => wav.setAll(at, value.codeUnits);
    tag(0, 'RIFF');
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint32(24, 16000, Endian.little);
    tag(36, 'data');
    data.setUint32(40, samples * 2, Endian.little);
    for (var i = 0; i < samples; i++) {
      data.setInt16(44 + i * 2, i.isEven ? 8000 : -8000, Endian.little);
    }

    final points = MouthCurveBuilder.build(
      wav: wav,
      ranges: [
        {'start': 1.0, 'end': 2.0},
      ],
    );
    String at(double t) =>
        points.lastWhere((p) => (p['t'] as double) <= t)['state'] as String;

    expect(at(0.5), 'closed');
    expect(at(1.5), 'wide');
    expect(at(2.5), 'closed');
  });
}
