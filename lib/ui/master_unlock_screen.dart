import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/factors.dart';
import '../core/hash_chain.dart';
import '../core/vault_repository.dart';
import '../state/vault_controller.dart';

/// 启动后输入主口令，解密保险库
class MasterUnlockScreen extends StatefulWidget {
  const MasterUnlockScreen({super.key});

  @override
  State<MasterUnlockScreen> createState() => _MasterUnlockScreenState();
}

class _MasterUnlockScreenState extends State<MasterUnlockScreen> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<VaultController>().unlock(_ctrl.text);
    } on WrongKeyException {
      _error = '主口令不正确，或库文件已损坏';
    } on ChainBrokenException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = '解锁失败：$e';
    }
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.lock_person, size: 64, color: VaultChainSeed.color),
                const SizedBox(height: 12),
                Text('链锁账密', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  '本机可用因子：${context.watch<VaultController>().activeFactors.map((f) => f.label).join(' · ')}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _ctrl,
                  obscureText: true,
                  onSubmitted: (_) => _unlock(),
                  decoration: const InputDecoration(
                    labelText: '主口令',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, style: TextStyle(color: c.error)),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _unlock,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('解锁保险库'),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class VaultChainSeed {
  static const Color color = Color(0xFF7C5CFF);
}

/// 因子图标
IconData factorIcon(VaultFactor f) {
  switch (f) {
    case VaultFactor.face:
      return Icons.face;
    case VaultFactor.iris:
      return Icons.visibility;
    case VaultFactor.fingerprint:
      return Icons.fingerprint;
    case VaultFactor.voice:
      return Icons.graphic_eq;
    case VaultFactor.key:
      return Icons.key;
  }
}
