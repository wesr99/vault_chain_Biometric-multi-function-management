import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../core/voice_features.dart';

class VoiceException implements Exception {
  const VoiceException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 声音扫描：录制 16kHz 单声道 WAV → 提取 mel 频谱特征 → 与注册模板比对。
class VoiceService {
  VoiceService([AudioRecorder? recorder]) : _rec = recorder ?? AudioRecorder();

  final AudioRecorder _rec;

  static const Duration enrollDuration = Duration(seconds: 3);
  static const Duration verifyDuration = Duration(seconds: 2);

  Future<bool> hasPermission() => _rec.hasPermission();

  Future<Uint8List> _record(Duration duration) async {
    if (!await _rec.hasPermission()) {
      throw const VoiceException('未授予麦克风权限，无法进行声音扫描');
    }
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}${Platform.pathSeparator}voice_${DateTime.now().microsecondsSinceEpoch}.wav';
    await _rec.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: VoiceFeatures.sampleRate,
        numChannels: 1,
      ),
      path: path,
    );
    await Future<void>.delayed(duration);
    final recorded = await _rec.stop();
    if (recorded == null) throw const VoiceException('录音失败');
    final bytes = await File(path).readAsBytes();
    try {
      await File(path).delete();
    } catch (_) {}
    return bytes;
  }

  Future<List<double>> captureFeature({Duration? duration}) async {
    final wav = await _record(duration ?? verifyDuration);
    return VoiceFeatures.extract(VoiceFeatures.parseWavPcm16(wav));
  }

  /// 注册：录制 [rounds] 次并合并为模板
  Future<List<double>> enroll({int rounds = 3}) async {
    final templates = <List<double>>[];
    for (var i = 0; i < rounds; i++) {
      templates.add(await captureFeature(duration: enrollDuration));
    }
    return VoiceFeatures.mergeTemplates(templates);
  }

  /// 验证：录制一次并与模板比对
  Future<bool> verify(List<double> template, double threshold) async {
    if (template.isEmpty) {
      throw const VoiceException('尚未注册声纹，请先完成声音注册');
    }
    final feature = await captureFeature();
    final score = VoiceFeatures.cosineSimilarity(feature, template);
    return score >= threshold;
  }

  void dispose() => _rec.dispose();
}
