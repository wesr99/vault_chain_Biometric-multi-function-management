import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/voice_features.dart';
import '../core/voice_text.dart';
import '../state/vault_controller.dart';
import 'master_unlock_screen.dart';

/// 声音因子双重验证：
///  ① 苹果设备端语音识别（离线）复述随机挑战短语 —— 证明“有人真的开口说了这句话”
///  ② 本地声纹比对 —— 证明“说话的是注册者本人”
/// 两步都通过才返回 true。
class VoiceVerifyScreen extends StatefulWidget {
  const VoiceVerifyScreen({super.key, required this.template});

  final List<double> template;

  @override
  State<VoiceVerifyScreen> createState() => _VoiceVerifyScreenState();
}

enum _Stage { phrase, voiceprint, done }

class _VoiceVerifyScreenState extends State<VoiceVerifyScreen> {
  _Stage _stage = _Stage.phrase;
  bool _busy = false;
  String? _message;
  late final String _phrase;
  bool _phraseOk = false;
  bool _voiceprintOk = false;

  @override
  void initState() {
    super.initState();
    _phrase = context.read<VaultController>().speech.pickPhrase();
  }

  Future<void> _listenPhrase() async {
    final speech = context.read<VaultController>().speech;
    setState(() {
      _busy = true;
      _message = '请大声朗读上面的句子…';
    });
    try {
      final heard = await speech.listenForPhrase();
      final ok = VoiceText.matches(heard, _phrase);
      setState(() {
        _busy = false;
        _phraseOk = ok;
        _message = ok
            ? '✓ 设备端识别："$heard"'
            : '✗ 识别到 "$heard"，与挑战短语不符';
        if (ok) _stage = _Stage.voiceprint;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _message = '✗ $e';
      });
    }
  }

  Future<void> _recordVoiceprint() async {
    final voice = context.read<VaultController>().voice;
    setState(() {
      _busy = true;
      _message = '录音中（2 秒），请朗读任意内容…';
    });
    try {
      final feature = await voice.captureFeature();
      final score = VoiceFeatures.cosineSimilarity(feature, widget.template);
      final threshold = context.read<VaultController>().state.voiceThreshold;
      final ok = score >= threshold;
      setState(() {
        _busy = false;
        _voiceprintOk = ok;
        _message = ok
            ? '✓ 声纹相似度 ${score.toStringAsFixed(3)} ≥ ${threshold.toStringAsFixed(2)}'
            : '✗ 声纹相似度 ${score.toStringAsFixed(3)} < ${threshold.toStringAsFixed(2)}';
        if (ok) _stage = _Stage.done;
      });
      if (ok) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _busy = false;
        _message = '✗ $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_phraseOk && _voiceprintOk);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('声音扫描'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              _StepTile(
                index: 1,
                title: '复述挑战短语（设备端识别）',
                state: _phraseOk ? _TileState.done : (_stage == _Stage.phrase ? _TileState.active : _TileState.pending),
              ),
              if (_stage == _Stage.phrase) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: c.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text('“$_phrase”',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _listenPhrase,
                  icon: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.mic),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('开始复述'),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _StepTile(
                index: 2,
                title: '声纹比对（本地）',
                state: _voiceprintOk
                    ? _TileState.done
                    : (_stage == _Stage.voiceprint ? _TileState.active : _TileState.pending),
              ),
              if (_stage == _Stage.voiceprint) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _recordVoiceprint,
                  icon: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.graphic_eq),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('录制 2 秒进行声纹比对'),
                  ),
                ),
              ],
              if (_message != null) ...[
                const SizedBox(height: 16),
                Text(_message!, style: TextStyle(color: c.onSurfaceVariant)),
              ],
              const SizedBox(height: 24),
              const Text(
                '说明：苹果不向第三方 App 开放 Siri 声纹接口，这里使用 iOS 自带的设备端语音识别'
                '（requiresOnDeviceRecognition，离线）做挑战短语复述，再叠加本地声纹比对。',
                style: TextStyle(fontSize: 12, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _TileState { pending, active, done }

class _StepTile extends StatelessWidget {
  const _StepTile({required this.index, required this.title, required this.state});
  final int index;
  final String title;
  final _TileState state;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final color = switch (state) {
      _TileState.done => Colors.greenAccent,
      _TileState.active => VaultChainSeed.color,
      _TileState.pending => c.outline,
    };
    return Row(children: [
      Icon(state == _TileState.done ? Icons.check_circle : Icons.radio_button_unchecked, color: color),
      const SizedBox(width: 10),
      Expanded(child: Text('$index. $title', style: TextStyle(color: color, fontWeight: FontWeight.bold))),
    ]);
  }
}
