import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vault_chain/core/voice_features.dart';

/// 生成 16-bit 单声道 WAV
Uint8List wav(List<double> samples) {
  final data = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(i * 2, (samples[i].clamp(-1, 1) * 32767).round(), Endian.little);
  }
  final header = ByteData(44);
  final ascii = (String s, int o) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(o + i, s.codeUnitAt(i));
    }
  };
  ascii('RIFF', 0);
  header.setUint32(4, 36 + data.lengthInBytes, Endian.little);
  ascii('WAVE', 8);
  ascii('fmt ', 12);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // mono
  header.setUint32(24, VoiceFeatures.sampleRate, Endian.little);
  header.setUint32(28, VoiceFeatures.sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii('data', 36);
  header.setUint32(40, data.lengthInBytes, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...data.buffer.asUint8List()]);
}

/// 带共振峰的合成语音：基频 f0 + 若干谐波 + 幅度包络
List<double> tone(double f0, List<double> formants, double seconds, {double noise = 0.02}) {
  final n = (VoiceFeatures.sampleRate * seconds).round();
  final r = Random(7);
  return List<double>.generate(n, (i) {
    final t = i / VoiceFeatures.sampleRate;
    var v = 0.0;
    for (var h = 1; h <= 12; h++) {
      var amp = 1.0 / h;
      for (final f in formants) {
        amp += 0.8 / (1 + ((f0 * h - f) / 80).abs());
      }
      v += amp * sin(2 * pi * f0 * h * t);
    }
    v /= 12;
    v *= 0.5 * (1 - cos(2 * pi * t / seconds)); // 包络
    return v + (r.nextDouble() - 0.5) * noise;
  });
}

void main() {
  test('解析 WAV 头并得到采样', () {
    final bytes = wav(List<double>.filled(1600, 0.5));
    final s = VoiceFeatures.parseWavPcm16(bytes);
    expect(s, hasLength(1600));
    expect(s.first, closeTo(0.5, 0.01));
  });

  test('拒绝多声道 / 非 PCM16', () {
    final bytes = wav(List<double>.filled(1600, 0));
    final bd = ByteData.sublistView(bytes);
    bd.setUint16(22, 2, Endian.little);
    expect(() => VoiceFeatures.parseWavPcm16(bytes), throwsFormatException);
  });

  test('同一说话人特征相似度高，不同说话人相似度低', () {
    final a1 = VoiceFeatures.extract(tone(120, [500, 1500, 2500], 1.5));
    final a2 = VoiceFeatures.extract(tone(122, [500, 1500, 2500], 1.5));
    final b = VoiceFeatures.extract(tone(240, [800, 2200, 3200], 1.5));
    expect(VoiceFeatures.cosineSimilarity(a1, a2), greaterThan(0.97));
    expect(VoiceFeatures.cosineSimilarity(a1, b), lessThan(VoiceFeatures.cosineSimilarity(a1, a2)));
    expect(a1, hasLength(VoiceFeatures.dimension));
  });

  test('静音丢弃与模板合并', () {
    final noisy = [...List<double>.filled(8000, 0.0), ...tone(100, [400, 1200], 1.0)];
    final f = VoiceFeatures.extract(noisy);
    expect(f, hasLength(VoiceFeatures.dimension));
    final merged = VoiceFeatures.mergeTemplates([f, f]);
    expect(VoiceFeatures.cosineSimilarity(merged, f), closeTo(1.0, 1e-9));
  });

  test('录音过短抛出', () {
    expect(() => VoiceFeatures.extract(List<double>.filled(100, 0)),
        throwsArgumentError);
  });
}
