import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vault_chain/core/app_config.dart';
import 'package:vault_chain/core/factors.dart';

/// 守护三条约束：① 瞳孔因子暂不启用；② 代码中不存在任何网络访问；③ 不依赖网络库。
void main() {
  test('启用因子为人脸、指纹、声音、密钥（瞳孔暂跳过）', () {
    expect(AppConfig.enabledFactors,
        {VaultFactor.face, VaultFactor.fingerprint, VaultFactor.voice, VaultFactor.key});
    expect(AppConfig.enabledFactors, isNot(contains(VaultFactor.iris)));
    expect(AppConfig.allowNetwork, isFalse);
  });

  test('filterEnabled 会剔除未启用因子并保持顺序', () {
    final r = AppConfig.filterEnabled(
        [VaultFactor.voice, VaultFactor.key, VaultFactor.iris, VaultFactor.face]);
    expect(r, [VaultFactor.face, VaultFactor.voice, VaultFactor.key]);
  });

  test('lib/ 中不存在网络访问代码', () {
    final forbidden = RegExp(
        r'HttpClient|dart:html|package:http\b|package:dio\b|Socket\.|SecureSocket|Uri\.https?\(|https?://');
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      // 忽略注释行
      final code = text
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      if (forbidden.hasMatch(code)) offenders.add(f.path);
    }
    expect(offenders, isEmpty, reason: '以下文件包含网络相关代码：$offenders');
  });

  test('pubspec 不依赖网络库', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final lib in ['http:', 'dio:', 'graphql', 'firebase', 'socket_io', 'web_socket', 'share_plus']) {
      expect(pubspec, isNot(contains(lib)), reason: '不应依赖 $lib');
    }
  });

  test('Android manifest 强制移除网络权限', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android.permission.INTERNET" tools:node="remove"'));
    expect(manifest, isNot(contains('<uses-permission android:name="android.permission.INTERNET"/>')));
  });
}
