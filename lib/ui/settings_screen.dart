import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../core/app_config.dart';
import '../services/system_bridge.dart';
import 'master_unlock_screen.dart';

/// 设置：离线升级（Android）、关于。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;
  String? _message;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  Future<void> _offlineUpdate() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.any,
        allowedExtensions: const ['apk'],
        withData: false,
      );
      final file = picked?.files.singleOrNull;
      final src = file?.path;
      if (file == null || src == null) {
        setState(() => _busy = false);
        return;
      }
      final bytes = await File(src).readAsBytes();
      final sha = sha256.convert(bytes).toString();

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认安装此升级包？'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('文件：${file.name}'),
            const SizedBox(height: 8),
            const Text('SHA-256（请与发布说明核对）：'),
            SelectableText(sha, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
            const SizedBox(height: 8),
            const Text('安装前会核对新旧 APK 的签名证书，不一致将拒绝安装。'),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('安装')),
          ],
        ),
      );
      if (confirmed != true) {
        setState(() => _busy = false);
        return;
      }

      // 复制到应用缓存目录（FileProvider 仅共享该目录）
      final cache = await getTemporaryDirectory();
      final dest = File('${cache.path}${Platform.pathSeparator}update.apk');
      await dest.writeAsBytes(bytes, flush: true);

      if (!await SystemBridge.canInstallApks()) {
        await SystemBridge.requestInstallPermission();
        setState(() {
          _busy = false;
          _message = '请在系统设置中允许本应用“安装未知应用”，然后再次选择 APK。';
        });
        return;
      }
      await SystemBridge.installApk(dest.path);
      setState(() {
        _busy = false;
        _message = '已交给系统安装器，请按系统提示完成升级。';
      });
    } on PlatformException catch (e) {
      setState(() {
        _busy = false;
        _message = switch (e.code) {
          'SIGNATURE_MISMATCH' => '✗ 升级包签名与当前版本不一致，已拒绝安装。',
          'FILE_MISSING' => '✗ 升级包文件不存在。',
          _ => '✗ 安装失败：${e.message}',
        };
      });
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
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.system_update, color: VaultChainSeed.color),
                title: const Text('离线升级'),
                subtitle: Text(_isAndroid
                    ? '选择本地 .apk 文件，核对签名后交给系统安装器。App 本身不联网。'
                    : 'iOS 通过 App Store / TestFlight 更新，无需此入口。'),
                enabled: _isAndroid && !_busy,
                onTap: _offlineUpdate,
                trailing: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.chevron_right),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(_message!, style: TextStyle(color: c.onSurfaceVariant, fontSize: 13)),
                ),
            ]),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(children: [
              const ListTile(
                leading: Icon(Icons.wifi_off),
                title: Text('网络'),
                subtitle: Text('本应用无网络权限、无联网代码。WiFi / SIM / VPN 对它均无效。'),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('版本'),
                subtitle: Text('链锁账密 ${AppConfig.appVersion}'),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}
