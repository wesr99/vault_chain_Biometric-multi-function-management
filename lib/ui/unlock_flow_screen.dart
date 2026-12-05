import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/factors.dart';
import '../state/vault_controller.dart';
import 'master_unlock_screen.dart';
import 'voice_verify_screen.dart';

/// 通用多因子验证流程：按顺序逐一验证给定因子，全部通过才回调 [onComplete]。
///
/// 用于三种场景：
///  - 打开账密组（onComplete = 生成哈希并解密）
///  - 初始化 / 导入前的“全部启用因子必须通过”门禁
///  - 备份导出前对随机已打开组再做一次验证
/// 任一因子连续 3 次失败 → 中止，不触发 onComplete。
class FactorFlowScreen extends StatefulWidget {
  const FactorFlowScreen({
    super.key,
    required this.factors,
    this.title = '身份验证',
    this.voiceTemplate,
    this.accessKeyExpected,
    this.onComplete,
  });

  final List<VaultFactor> factors;
  final String title;

  /// 保险库尚不存在（初始化）时，用这个声纹模板
  final List<double>? voiceTemplate;

  /// 保险库尚不存在时，用这个解锁密钥做“密钥输入”校验
  final String? accessKeyExpected;

  final Future<void> Function()? onComplete;

  @override
  State<FactorFlowScreen> createState() => _FactorFlowScreenState();
}

class _FactorFlowScreenState extends State<FactorFlowScreen> {
  static const int _maxAttemptsPerFactor = 3;

  int _index = 0;
  int _attempts = 0;
  bool _busy = false;
  String? _message;
  bool _failed = false;

  VaultFactor get _current =>
      widget.factors[_index.clamp(0, widget.factors.length - 1)];

  Future<void> _run() async {
    final controller = context.read<VaultController>();
    setState(() {
      _busy = true;
      _message = null;
    });
    bool ok;
    try {
      switch (_current) {
        case VaultFactor.voice:
          final template = widget.voiceTemplate ?? controller.state.voiceTemplate;
          if (!mounted) return;
          _busy = false;
          ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                  builder: (_) => VoiceVerifyScreen(template: template))) ??
              false;
          if (!mounted) return;
          setState(() => _busy = false);
          _settle(ok);
          return;
        case VaultFactor.key:
          final key = await _askAccessKey();
          if (key == null) {
            setState(() => _busy = false);
            return; // 用户取消，不计入失败
          }
          ok = widget.accessKeyExpected != null
              ? key == widget.accessKeyExpected
              : await controller.verifyFactor(_current, accessKey: key);
        case VaultFactor.face:
        case VaultFactor.iris:
        case VaultFactor.fingerprint:
          ok = await controller.verifyFactor(_current);
      }
    } catch (e) {
      ok = false;
      _message = '因子执行出错：$e';
    }
    if (!mounted) return;
    _settle(ok);
  }

  void _settle(bool ok) {
    if (ok) {
      setState(() {
        _busy = false;
        _attempts = 0;
        _index++;
        _message = '✓ ${_current.label} 通过';
      });
      if (_index >= widget.factors.length) {
        final cb = widget.onComplete;
        if (cb == null) {
          Navigator.of(context).pop(true);
        } else {
          cb().then((_) {
            if (mounted) Navigator.of(context).pop(true);
          }).catchError((Object e) {
            if (mounted) {
              setState(() {
                _busy = false;
                _failed = true;
                _message = '后续处理失败：$e';
              });
            }
          });
        }
      }
      return;
    }
    _attempts++;
    final remaining = _maxAttemptsPerFactor - _attempts;
    setState(() {
      _busy = false;
      if (remaining <= 0) {
        _failed = true;
        _message = '✗ ${_current.label} 连续 $_maxAttemptsPerFactor 次失败，验证中止';
      } else {
        _message = '✗ ${_current.label} 未通过，还可重试 $remaining 次';
      }
    });
  }

  Future<String?> _askAccessKey() {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('密钥输入'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: '解锁密钥'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('确定')),
        ],
      ),
    ).whenComplete(ctrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final factors = widget.factors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('请按顺序完成以下 ${factors.length} 种因子：'),
              const SizedBox(height: 16),
              Row(children: [
                for (var i = 0; i < factors.length; i++)
                  Expanded(
                    child: _FactorChip(
                      factor: factors[i],
                      state: i < _index
                          ? _ChipState.done
                          : (i == _index ? _ChipState.active : _ChipState.pending),
                    ),
                  ),
              ]),
              const Spacer(),
              if (_message != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerHighest.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(_message!),
                ),
              const SizedBox(height: 16),
              if (_failed)
                FilledButton.tonal(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('放弃，本次验证失败'),
                  ),
                )
              else
                FilledButton.icon(
                  onPressed: _busy ? null : _run,
                  icon: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(factorIcon(_current)),
                  label: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(_busy
                        ? _busyLabel(_current)
                        : '进行${_current.label}（${_index + 1}/${factors.length}）'),
                  ),
                ),
              const SizedBox(height: 8),
              const Text(
                '任一因子连续 3 次失败将中止，不会生成任何哈希或痕迹。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  static String _busyLabel(VaultFactor f) {
    switch (f) {
      case VaultFactor.voice:
        return '等待声音验证…';
      case VaultFactor.key:
        return '等待输入…';
      default:
        return '等待系统验证…';
    }
  }
}

enum _ChipState { pending, active, done }

class _FactorChip extends StatelessWidget {
  const _FactorChip({required this.factor, required this.state});
  final VaultFactor factor;
  final _ChipState state;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final color = switch (state) {
      _ChipState.done => Colors.greenAccent,
      _ChipState.active => VaultChainSeed.color,
      _ChipState.pending => c.outline,
    };
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: state == _ChipState.active ? 0.18 : 0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(children: [
        Icon(state == _ChipState.done ? Icons.check : factorIcon(factor), color: color),
        const SizedBox(height: 6),
        Text(factor.label, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: color)),
      ]),
    );
  }
}
