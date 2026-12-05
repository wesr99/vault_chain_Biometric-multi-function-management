import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../core/factors.dart';

/// 系统生物识别（Face ID / Face Unlock / 指纹 / 瞳孔降级）。
class BiometricService {
  BiometricService([LocalAuthentication? auth]) : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  /// 设备上“可参与随机组合”的因子列表。
  ///
  /// 规则（瞳孔 / 声音暂不启用）：
  /// - 系统报告 face → 人脸扫描
  /// - 系统报告 fingerprint（iOS 为 touch）→ 指纹扫描
  /// - 密钥输入 始终可用
  Future<List<VaultFactor>> availableFactors() async {
    final set = <VaultFactor>{};
    try {
      if (await _auth.isDeviceSupported()) {
        final bio = await _auth.getAvailableBiometrics();
        if (bio.contains(BiometricType.face)) set.add(VaultFactor.face);
        if (bio.contains(BiometricType.fingerprint) ||
            bio.contains(BiometricType.strong) && bio.length == 1) {
          set.add(VaultFactor.fingerprint);
        }
      }
    } catch (_) {
      // 模拟器 / 无生物识别硬件：仅剩密钥
    }
    set.add(VaultFactor.key);
    final list = set.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    return list;
  }

  Future<bool> authenticate(VaultFactor factor) async {
    if (!factor.isSystemBiometric) {
      throw ArgumentError('${factor.label} 不是系统生物识别因子');
    }
    try {
      return await _auth.authenticate(
        localizedReason: '请完成「${factor.label}」以打开账密组',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } on PlatformException catch (e) {
      final code = e.code;
      if (code == 'not_enrolled' ||
          code == 'not_available' ||
          code == 'otherOperatingSystem' ||
          code == 'biometric_not_available' ||
          code == 'biometric_not_enrolled') {
        return false;
      }
      rethrow;
    }
  }
}
