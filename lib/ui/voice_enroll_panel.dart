import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/voice_features.dart';
import '../state/vault_controller.dart';

/// 声纹注册面板：录制 3 段 → 合并模板 → 回调
class VoiceEnrollPanel extends StatefulWidget {
  const VoiceEnrollPanel({super.key, required this.onDone, this.rounds = 3});

  final void Function(List<double> template) onDone;
  final int rounds;

  @override
  State<VoiceEnrollPanel> createState() => _VoiceEnrollPanelState();
}

class _VoiceEnrollPanelState extends State<VoiceEnrollPanel> {
  static const Duration _enrollDuration = Duration(seconds: 3);

  final List<List<double>> _features = [];
  bool _recording = false;
  String? _error;

  int get _done => _features.length;

  Future<void> _record() async {
    final voice = context.read<VaultController>().voice;
    setState(() {
      _recording = true;
      _error = null;
    });
    try {
      _features.add(await voice.captureFeature(duration: _enrollDuration));
      if (_features.length >= widget.rounds) {
        widget.onDone(VoiceFeatures.mergeTemplates(_features));
      }
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) setState(() => _recording = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        for (var i = 0; i < widget.rounds; i++)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Icon(
              i < _done ? Icons.check_circle : Icons.radio_button_unchecked,
              color: i < _done ? Colors.greenAccent : c.outline,
            ),
          ),
        const Spacer(),
        FilledButton.tonal(
          onPressed: _recording || _done >= widget.rounds ? null : _record,
          child: Text(_recording
              ? '录音中…'
              : (_done == 0 ? '开始录音' : '录下一段')),
        ),
      ]),
      if (_done >= widget.rounds)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('声纹模板已生成 ✓', style: TextStyle(color: Colors.greenAccent)),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_error!, style: TextStyle(color: c.error)),
        ),
    ]);
  }
}
