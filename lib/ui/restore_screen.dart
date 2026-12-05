import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/backup_codec.dart';
import '../state/vault_controller.dart';
import 'unlock_flow_screen.dart';

/// 新机导入：选择备份文件 → 输入两把密钥解密并校验导出凭证 →
/// 全部启用因子逐一验证 → 以本机设备密钥重新加密落盘。
class RestoreScreen extends StatefulWidget {
  const RestoreScreen({super.key});

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  final _master = TextEditingController();
  final _access = TextEditingController();
  BackupPayload? _payload;
  Uint8List? _bytes;
  String? _fileName;
  String? _message;
  bool _busy = false;
  bool _gatePassed = false;

  @override
  void dispose() {
    _master.dispose();
    _access.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final result = await FilePicker.pickFiles(type: FileType.any, withData: true);
    final file = result?.files.singleOrNull;
    if (file == null) return;
    setState(() {
      _fileName = file.name;
      _bytes = file.bytes;
      _payload = null;
      _gatePassed = false;
      _message = null;
    });
  }

  Future<void> _decrypt() async {
    final bytes = _bytes;
    if (bytes == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final payload = await BackupCodec.decode(
        bytes: bytes,
        masterPassphrase: _master.text,
        accessKey: _access.text,
      );
      setState(() {
        _payload = payload;
        _message = '✓ 备份已解密，导出凭证校验通过（${payload.exportedAt.toLocal()}）。\n'
            '包含 ${payload.state.groups.length} 个账密组、${payload.state.allRecords.length} 条痕迹。'
            '请继续完成全部因子验证。';
      });
    } on BackupException catch (e) {
      setState(() => _message = '✗ ${e.message}');
    } catch (e) {
      setState(() => _message = '✗ 读取失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runGate() async {
    final payload = _payload;
    if (payload == null) return;
    final controller = context.read<VaultController>();
    final passed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => FactorFlowScreen(
              factors: controller.gateFactors,
              title: '导入前验证全部因子',
              voiceTemplate: payload.state.voiceTemplate,
              accessKeyExpected: _access.text,
            )));
    if (passed == true && mounted) {
      await controller.importBackup(payload, _master.text);
    } else {
      setState(() => _message = '因子验证未全部通过，未导入。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('从备份恢复')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('1. 选择原机导出的备份文件（.vcb）'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(_fileName ?? '选择备份文件'),
          ),
          const SizedBox(height: 20),
          const Text('2. 输入原机设置的两把密钥'),
          const SizedBox(height: 8),
          TextField(
            controller: _master,
            obscureText: true,
            decoration: const InputDecoration(labelText: '主口令', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _access,
            obscureText: true,
            decoration: const InputDecoration(labelText: '解锁密钥', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: (_busy || _bytes == null) ? null : _decrypt,
            child: Text(_busy ? '解密中…' : '解密并校验导出凭证'),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!, style: TextStyle(color: _message!.startsWith('✓') ? Colors.greenAccent : c.error)),
            ),
          const SizedBox(height: 20),
          const Text('3. 全部启用因子逐一验证（新机设备）'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _payload == null ? null : _runGate,
            icon: Icon(_gatePassed ? Icons.check_circle : Icons.verified_user,
                color: _gatePassed ? Colors.greenAccent : null),
            label: const Text('开始验证并导入'),
          ),
          const SizedBox(height: 24),
          Text(
            '导入说明：备份文件本身用两把密钥加密，与设备无关；导入后会用本机的设备绑定密钥重新加密，'
            '并沿用备份中的哈希链继续延伸。原机数据需在原机上执行“备份与转移 → 销毁原机数据”。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
