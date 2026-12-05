import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/backup_codec.dart';
import '../state/vault_controller.dart';
import '../services/system_bridge.dart';
import 'master_unlock_screen.dart';
import 'unlock_flow_screen.dart';

/// 备份与转移：
///  1. 随机抽一个“曾打开过”的账密组，重新走完整随机因子验证，生成新哈希作为导出凭证
///  2. 输入主口令 + 解锁密钥，加密导出备份文件
///  3. 确认备份已安全保存后，本机数据全部销毁
class TransferScreen extends StatefulWidget {
  const TransferScreen({super.key});

  @override
  State<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends State<TransferScreen> {
  bool _busy = false;
  String? _message;
  String? _exportedPath;

  Future<void> _start() async {
    final controller = context.read<VaultController>();
    final plan = controller.planExportGate();
    if (plan == null) {
      setState(() => _message = '当前没有任何账密组被打开过，无法生成导出凭证。请先至少打开一个账密组。');
      return;
    }
    setState(() {
      _busy = true;
      _message = '正在对「${plan.group.name}」进行随机因子验证…';
    });
    final passed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => FactorFlowScreen(
              factors: plan.factors,
              title: '备份前验证「${plan.group.name}」',
              onComplete: () => controller.completeExportGate(plan),
            )));
    if (passed != true) {
      setState(() {
        _busy = false;
        _message = '验证未通过，未生成导出凭证，备份中止。';
      });
      return;
    }
    if (!mounted) return;
    // 凭证 = 链头
    final proof = controller.state.allRecords
        .reduce((a, b) => a.time.isAfter(b.time) ? a : b);
    final keys = await _askKeys();
    if (keys == null) {
      setState(() {
        _busy = false;
        _message = '已取消输入密钥，备份未导出。';
      });
      return;
    }
    try {
      final bytes = await controller.buildBackup(
        proof: proof,
        masterPassphrase: keys.$1,
        accessKey: keys.$2,
      );
      final path = await FilePicker.saveFile(
        dialogTitle: '保存链锁账密备份',
        fileName: 'vault_chain_backup_${DateTime.now().millisecondsSinceEpoch}.vcb',
        bytes: bytes,
        type: FileType.any,
      );
      if (path == null) {
        setState(() {
          _busy = false;
          _message = '未选择保存位置，备份未导出。';
        });
        return;
      }
      setState(() {
        _busy = false;
        _exportedPath = path;
        _message = '备份已导出：$path\n\n导出凭证哈希 ${proof.hash.substring(0, 16)}…\n'
            '请确认新机已成功导入后，再执行原机销毁。';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _message = '导出失败：$e';
      });
    }
  }

  Future<(String, String)?> _askKeys() {
    final master = TextEditingController();
    final access = TextEditingController();
    return showDialog<(String, String)>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('加密备份'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('新机导入时需要输入同样的两把密钥。'),
          const SizedBox(height: 12),
          TextField(
            controller: master,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: '主口令'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: access,
            obscureText: true,
            decoration: const InputDecoration(labelText: '解锁密钥'),
            onSubmitted: (_) => Navigator.pop(ctx, (master.text, access.text)),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, (master.text, access.text)),
            child: const Text('导出'),
          ),
        ],
      ),
    ).whenComplete(() {
      master.dispose();
      access.dispose();
    });
  }

  Future<void> _confirmWipe() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('确认销毁原机数据？'),
        content: const Text(
          '这将删除本机的：加密账密库、设备绑定密钥、声纹模板、全部使用痕迹。\n'
          '此操作不可撤销。请确认备份文件已保存到新机或安全位置。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('暂不销毁')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认销毁'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await context.read<VaultController>().wipeEverything();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const WipedScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final state = context.watch<VaultController>().state;
    final openedCount = state.groups.where((g) => g.accessLog.isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(title: const Text('备份与转移到新机')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const _StepCard(
            n: 1,
            title: '随机抽取一个“曾打开过”的账密组',
            body: '系统从所有留下过使用痕迹的账密组里随机抽一个，重新进行完整的随机因子验证，'
                '通过后生成一条新的哈希，作为本备份的导出凭证。',
          ),
          const _StepCard(
            n: 2,
            title: '用两把密钥加密备份',
            body: '备份文件用「主口令 + 解锁密钥」派生的密钥加密，与设备无关。新机导入时需要输入同样的密钥，'
                '并再次通过全部启用因子验证，哈希链在新机上继续延续。',
          ),
          const _StepCard(
            n: 3,
            title: '原机自动销毁',
            body: '确认备份已保存后，原机删除加密库、设备密钥、声纹模板和全部痕迹；Android 还会弹出系统卸载确认。',
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: (openedCount > 0 ? c.primaryContainer : c.errorContainer).withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(openedCount > 0
                ? '可用的已打开账密组：$openedCount 个，可以备份。'
                : '尚无被打开过的账密组，暂不能备份。'),
          ),
          if (_message != null)
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy ? null : _start,
            icon: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.enhanced_encryption),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('开始验证并导出备份'),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(foregroundColor: c.error),
            onPressed: _exportedPath == null ? null : _confirmWipe,
            icon: const Icon(Icons.delete_forever),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('备份已保存，销毁原机数据'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({required this.n, required this.title, required this.body});
  final int n;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(backgroundColor: VaultChainSeed.color, child: Text('$n')),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(body, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// 原机数据已销毁
class WipedScreen extends StatelessWidget {
  const WipedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.delete_sweep_outlined, size: 72, color: Colors.greenAccent),
            const SizedBox(height: 16),
            const Text('原机数据已销毁', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text(
              '加密账密库、设备绑定密钥、声纹模板与全部使用痕迹均已从本机删除。\n'
              '现在可以在新机上安装本应用并选择「从备份恢复」。',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (!kIsWeb && Platform.isAndroid)
              FilledButton.tonal(
                onPressed: () => SystemBridge.requestUninstall(),
                child: const Text('卸载本应用'),
              ),
          ]),
        ),
      ),
    );
  }
}
