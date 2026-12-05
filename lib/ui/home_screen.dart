import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_config.dart';
import '../core/factors.dart';
import '../core/hash_chain.dart';
import '../core/models.dart';
import '../state/vault_controller.dart';
import 'access_log_screen.dart';
import 'group_screen.dart';
import 'master_unlock_screen.dart';
import 'settings_screen.dart';
import 'transfer_screen.dart';
import 'unlock_flow_screen.dart';

/// 账密组列表（每个组 = 一个独立锁定的账密层）
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final state = controller.state;
    return Scaffold(
      appBar: AppBar(
        title: const Text('链锁账密'),
        actions: [
          IconButton(
            tooltip: '备份与转移到新机',
            icon: const Icon(Icons.swap_horiz),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const TransferScreen())),
          ),
          IconButton(
            tooltip: '访问痕迹（哈希链）',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AccessLogScreen())),
          ),
          IconButton(
            tooltip: '设置（离线升级）',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const SettingsScreen())),
          ),
          IconButton(
            tooltip: '立即锁定',
            icon: const Icon(Icons.lock),
            onPressed: controller.lock,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('新建账密组'),
        onPressed: () => _addGroup(context, controller),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _ChainBanner(
            head: state.lastHash,
            count: state.allRecords.length,
            factors: controller.activeFactors,
          ),
          const SizedBox(height: 12),
          if (state.groups.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Column(children: [
                Icon(Icons.folder_off, size: 56),
                SizedBox(height: 12),
                Text('还没有账密组。\n点右下角“新建账密组”开始。', textAlign: TextAlign.center),
              ]),
            ),
          for (final g in state.groups) _GroupTile(group: g),
        ],
      ),
    );
  }

  Future<void> _addGroup(BuildContext context, VaultController controller) async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _NameDialog(),
    );
    if (name != null && name.trim().isNotEmpty) {
      await controller.addGroup(name.trim());
    }
  }
}

class _NameDialog extends StatefulWidget {
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('新建账密组'),
        content: TextField(
          controller: _ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：工作邮箱 / 服务器 / 支付'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, _ctrl.text), child: const Text('创建')),
        ],
      );
}

class _ChainBanner extends StatelessWidget {
  const _ChainBanner(
      {required this.head, required this.count, required this.factors});
  final String head;
  final int count;
  final List<VaultFactor> factors;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        const Icon(Icons.link, color: VaultChainSeed.color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('当前链头', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(
              '${head.substring(0, 16)}…${head.substring(head.length - 8)}',
              style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.onSurfaceVariant),
            ),
            Text('已产生 $count 条使用痕迹', style: Theme.of(context).textTheme.bodySmall),
            Text(
              factors.length < AppConfig.factorsPerUnlock
                  ? '注意：本机仅有 ${factors.length} 种可用因子（${factors.map((f) => f.label).join(' · ')}），每次需全部通过'
                  : '每次随机抽取 ${AppConfig.factorsPerUnlock} 种：${factors.map((f) => f.label).join(' · ')}',
              style: TextStyle(fontSize: 11, color: c.onSurfaceVariant),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group});
  final CredentialGroup group;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final opened = controller.openedOf(group.id);
    final last = group.lastAccess;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: Icon(opened == null ? Icons.lock_outline : Icons.lock_open,
            color: opened == null ? Colors.orangeAccent : Colors.greenAccent),
        title: Text(group.name, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(last == null
            ? '尚未被打开 · 链头已同步'
            : '上次打开 ${_fmt(last.time)} · 共 ${group.accessLog.length} 次'),
        trailing: opened == null
            ? const Icon(Icons.chevron_right)
            : const Icon(Icons.remove_red_eye_outlined),
        onTap: () => _open(context, controller, opened),
      ),
    );
  }

  Future<void> _open(
      BuildContext context, VaultController controller, OpenedGroup? opened) async {
    if (opened != null) {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => GroupScreen(groupId: group.id)));
      return;
    }
    try {
      final plan = controller.planUnlock(group);
      if (!context.mounted) return;
      final result = await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => FactorFlowScreen(
                factors: plan.factors,
                title: '打开「${group.name}」',
                onComplete: () => controller.completeUnlock(plan),
              )));
      if (result == true && context.mounted) {
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => GroupScreen(groupId: group.id)));
      }
    } on ChainBrokenException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('链已断裂，拒绝打开：${e.message}')));
      }
    } on StateError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  static String _fmt(DateTime t) {
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }
}
