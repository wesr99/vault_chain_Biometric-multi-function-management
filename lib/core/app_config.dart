import 'package:flutter/foundation.dart';

import 'factors.dart';

/// 全局配置。瞳孔因子暂不启用；声音因子 = 苹果设备端语音识别复述挑战短语 + 本地声纹。
class AppConfig {
  const AppConfig._();

  /// 参与随机组合的因子（暂跳过 瞳孔）
  static const Set<VaultFactor> enabledFactors = {
    VaultFactor.face,
    VaultFactor.fingerprint,
    VaultFactor.voice,
    VaultFactor.key,
  };

  /// 仅调试构建、且以 --dart-define=VAULT_DEBUG_SKIP_VOICE=true 运行时跳过声音因子。
  /// 用于模拟器测试（模拟器通常没有离线语音识别）。release 构建永远是 false。
  static final bool debugSkipVoice =
      kDebugMode && const bool.fromEnvironment('VAULT_DEBUG_SKIP_VOICE');

  /// 实际启用集合
  static Set<VaultFactor> get effectiveFactors => debugSkipVoice
      ? enabledFactors.difference({VaultFactor.voice})
      : enabledFactors;

  /// 每次解锁要求的因子数量；设备可用数不足时按可用数执行
  static const int factorsPerUnlock = 3;

  /// 纯本地运行：禁止任何网络访问（由测试守护 + Android manifest 移除 INTERNET 权限）
  static const bool allowNetwork = false;

  /// 当前版本号（与 pubspec.yaml 的 version 保持一致；发布 APK 时在 README 记录其 SHA-256）
  static const String appVersion = '0.1.0';

  static List<VaultFactor> filterEnabled(Iterable<VaultFactor> available) =>
      available.where(effectiveFactors.contains).toList()
        ..sort((a, b) => a.index.compareTo(b.index));
}
