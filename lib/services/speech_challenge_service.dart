import 'dart:math';

import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/voice_text.dart';

/// 声音因子第一重：调用系统设备端语音识别（iOS 为苹果 Speech 框架，
/// requiresOnDeviceRecognition = true；Android 优先离线识别），复述随机挑战短语。
///
/// 说明：苹果不向第三方 App 开放 Siri 的个人声纹接口，这是 iOS 上可用的
/// 官方设备端语音能力，全程离线。
class SpeechChallengeService {
  SpeechChallengeService([SpeechToText? stt]) : _stt = stt ?? SpeechToText();

  final SpeechToText _stt;
  bool _initialized = false;

  /// 设备端识别是否可用（初始化失败通常是无离线语音包或未授权）
  bool get isAvailable => _initialized;

  Future<bool> init() async {
    if (_initialized) return true;
    try {
      _initialized = await _stt.initialize(
        onError: (SpeechRecognitionError e) => lastError = e.errorMsg,
        onStatus: (String s) => lastStatus = s,
      );
    } catch (_) {
      _initialized = false;
    }
    return _initialized;
  }

  String? lastError;
  String? lastStatus;

  /// 随机挑一句挑战短语
  String pickPhrase([Random? random]) {
    final r = random ?? Random.secure();
    return VoiceText.challengePhrases[r.nextInt(VoiceText.challengePhrases.length)];
  }

  /// 监听并返回识别文本；超时返回已得到的最后结果
  Future<String> listenForPhrase({
    Duration listenFor = const Duration(seconds: 6),
    String localeId = 'zh_CN',
  }) async {
    if (!await init()) {
      throw StateError('设备端语音识别不可用：${lastError ?? '初始化失败'}');
    }
    final completer = _Listener();
    await _stt.listen(
      onResult: (result) => completer.update(result.recognizedWords, result.finalResult),
      listenOptions: SpeechListenOptions(
        onDevice: true,
        listenFor: listenFor,
        localeId: localeId,
        partialResults: true,
        cancelOnError: true,
      ),
    );
    return completer.result(listenFor + const Duration(seconds: 2));
  }

  Future<void> stop() => _stt.stop();

  void dispose() => _stt.cancel();
}

class _Listener {
  String _text = '';
  bool _done = false;

  void update(String text, bool finalResult) {
    if (text.trim().length >= _text.trim().length) _text = text;
    if (finalResult) _done = true;
  }

  Future<String> result(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (!_done && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return _text;
  }
}
