import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_config.dart';
import '../core/factors.dart';
import '../state/vault_controller.dart';
import 'restore_screen.dart';
import 'unlock_flow_screen.dart';
import 'voice_enroll_panel.dart';

/// 首次使用：
///  1. 设置主口令 + 解锁密钥
///  2. 声音注册（3 段）
///  3. 全部启用因子逐一真实验证通过 —— 才允许创建保险库
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _form = GlobalKey<FormState>();
  final _master = TextEditingController();
  final _master2 = TextEditingController();
  final _access = TextEditingController();
  final _access2 = TextEditingController();
  List<double>? _voiceTemplate;
  bool _busy = false;
  bool _gatePassed = false;
  String? _error;

  @override
  void dispose() {
    _master.dispose();
    _master2.dispose();
    _access.dispose();
    _access2.dispose();
    super.dispose();
  }

  List<VaultFactor> get _gateFactors {
    final enabled = VaultFactor.values
        .where((f) => f != VaultFactor.iris)
        .toList();
    final available = context.read<VaultController>().activeFactors;
    // 保险库尚未创建，activeFactors 来自设备探测
    return available.isNotEmpty ? available : enabled;
  }

  Future<void> _runGate() async {
    if (!_form.currentState!.validate()) return;
    if (_voiceTemplate == null && AppConfig.effectiveFactors.contains(VaultFactor.voice)) {
      setState(() => _error = '请先完成声音注册（3 段录音）');
      return;
    }
    final passed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => FactorFlowScreen(
              factors: _gateFactors,
              voiceTemplate: _voiceTemplate!,
              accessKeyExpected: _access.text,
            )));
    setState(() {
      _gatePassed = passed == true;
      _error = passed == true ? null : '因子验证未全部通过，无法创建保险库。';
    });
  }

  Future<void> _finish() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<VaultController>().createVault(
            masterPassphrase: _master.text,
            accessKey: _access.text,
            voiceTemplates: [_voiceTemplate!],
          );
    } catch (e) {
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final gateFactors = _gateFactors;
    return Scaffold(
      appBar: AppBar(title: const Text('初始化链锁账密')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('第 1 步 · 设置两把密钥', style: t.titleMedium),
            const SizedBox(height: 6),
            const Text(
              '主口令：每次启动 App 时输入，用于解密整个保险库。\n'
              '解锁密钥：作为“密钥输入”因子，在随机组合抽到它时输入。两者不要相同。',
            ),
            const SizedBox(height: 16),
            Form(
              key: _form,
              child: Column(children: [
                TextFormField(
                  controller: _master,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '主口令', border: OutlineInputBorder()),
                  validator: (v) => (v == null || v.length < 6) ? '至少 6 位' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _master2,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '确认主口令', border: OutlineInputBorder()),
                  validator: (v) => v != _master.text ? '两次输入不一致' : null,
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _access,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: '解锁密钥（密钥因子）',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.length < 4) ? '至少 4 位' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _access2,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '确认解锁密钥', border: OutlineInputBorder()),
                  validator: (v) => v != _access.text ? '两次输入不一致' : null,
                ),
              ]),
            ),
            const SizedBox(height: 28),
            Text('第 2 步 · 声音注册', style: t.titleMedium),
            const SizedBox(height: 6),
            const Text('朗读 3 段各 3 秒的任意内容生成声纹模板。之后每次抽到声音因子，都要先复述随机挑战短语（苹果设备端识别），再做声纹比对。'),
            const SizedBox(height: 12),
            VoiceEnrollPanel(
              onDone: (template) => setState(() => _voiceTemplate = template),
            ),
            const SizedBox(height: 28),
            Text('第 3 步 · 验证全部启用因子', style: t.titleMedium),
            const SizedBox(height: 6),
            Text(
              '创建保险库前，以下因子必须逐一真实通过：${gateFactors.map((f) => f.label).join(' · ')}',
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                onPressed: (_voiceTemplate == null &&
                        AppConfig.effectiveFactors.contains(VaultFactor.voice))
                    ? null
                    : _runGate,
                  icon: Icon(_gatePassed ? Icons.check_circle : Icons.verified_user,
                      color: _gatePassed ? Colors.greenAccent : null),
                  label: Text(_gatePassed ? '已全部通过' : '开始验证'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: (_gatePassed && !_busy) ? _finish : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('创建保险库'),
                  ),
                ),
              ),
            ]),
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 8),
            const Text('已有备份文件？'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const RestoreScreen())),
              icon: const Icon(Icons.restore),
              label: const Text('从备份恢复到本机'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: TextStyle(color: c.error)),
              ),
            const SizedBox(height: 32),
            const _SecurityNote(),
          ],
        ),
      ),
    );
  }
}

class _SecurityNote extends StatelessWidget {
  const _SecurityNote();

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Text(
        '数据如何保护\n'
        '• 账密库经 AES-256-GCM 加密后仅存于本机，主密钥由“主口令 + 设备密钥”派生\n'
        '• 每个账密组使用独立密钥再次加密\n'
        '• 每次打开需随机通过启用因子；成功后生成哈希并写入痕迹，新哈希必须嵌入上一次哈希的片段\n'
        '• 痕迹被删改或某账密层未收到最近一次广播时，所有账密组拒绝打开\n'
        '• 无网络权限、无任何联网代码，纯本地运行',
        style: TextStyle(height: 1.5),
      ),
    );
  }
}
