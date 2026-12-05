import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/hash_chain.dart';
import '../state/vault_controller.dart';
import 'master_unlock_screen.dart';

/// 全部账密层的访问痕迹（哈希链），可手动触发链完整性校验
class AccessLogScreen extends StatefulWidget {
  const AccessLogScreen({super.key});

  @override
  State<AccessLogScreen> createState() => _AccessLogScreenState();
}

class _AccessLogScreenState extends State<AccessLogScreen> {
  String? _check;

  Future<void> _verify() async {
    try {
      await context.read<VaultController>().verifyChain();
      _check = '✓ 链完整：全部记录可从创世哈希重放，所有账密层链头一致';
    } on ChainBrokenException catch (e) {
      _check = '✗ ${e.message}';
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final records = controller.accessLog;
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('访问痕迹 · 哈希链')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FilledButton.tonalIcon(
          onPressed: _verify,
          icon: const Icon(Icons.verified_user),
          label: const Text('校验链完整性'),
        ),
        if (_check != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_check!, style: TextStyle(color: _check!.startsWith('✓') ? Colors.greenAccent : c.error)),
          ),
        const SizedBox(height: 16),
        if (records.isEmpty) const Text('尚无访问痕迹。'),
        for (var i = 0; i < records.length; i++)
          _RecordCard(record: records[i], index: records.length - i),
      ]),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.record, required this.index});
  final ChainRecord record;
  final int index;

  @override
  Widget build(BuildContext context) {
    final l = record.time.toLocal();
    final c = Theme.of(context).colorScheme;
    String two(int n) => n.toString().padLeft(2, '0');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('#$index', style: TextStyle(color: VaultChainSeed.color, fontWeight: FontWeight.bold)),
            const SizedBox(width: 8),
            Text('${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}'),
            const Spacer(),
            Text('组 ${record.groupId.substring(0, 6)}', style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
          ]),
          const SizedBox(height: 6),
          SelectableText('H  ${record.hash}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
          SelectableText('←  ${record.prevSegment}（上次哈希片段）',
              style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: c.onSurfaceVariant)),
          Text('因子  ${record.factorCodes.join(' · ')}', style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}
