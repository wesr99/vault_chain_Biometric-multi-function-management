import 'package:flutter/services.dart';

/// 系统级动作（原生 MethodChannel）：原机销毁后卸载、离线安装本地 APK。
/// iOS 不允许 App 自行卸载 / 安装，相关方法返回 false 或抛 PlatformException。
class SystemBridge {
  const SystemBridge._();

  static const MethodChannel _channel = MethodChannel('vault_chain/wipe');

  /// 返回是否已发起卸载（iOS / 不支持的平台返回 false）
  static Future<bool> requestUninstall() async {
    try {
      return await _channel.invokeMethod<bool>('uninstall') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 是否已获得“安装未知应用”授权
  static Future<bool> canInstallApks() async {
    try {
      return await _channel.invokeMethod<bool>('canInstallApks') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 跳转系统设置页让用户允许“安装未知应用”
  static Future<bool> requestInstallPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestInstallPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 把本地 APK 交给系统安装器；原生层会先核对签名证书。
  /// 抛出 PlatformException(code: SIGNATURE_MISMATCH / FILE_MISSING / BAD_PATH)。
  static Future<bool> installApk(String path) async {
    try {
      return await _channel.invokeMethod<bool>('installApk', {'path': path}) ?? false;
    } on MissingPluginException {
      return false;
    }
  }
}
