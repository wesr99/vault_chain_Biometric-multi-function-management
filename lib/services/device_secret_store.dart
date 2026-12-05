import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/factors.dart';

/// 设备绑定密钥：由系统 Keychain / Keystore 保管，参与主密钥派生。
/// 库文件被复制到其他设备后，因缺少此密钥而无法解密。
class DeviceSecretStore {
  DeviceSecretStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
        );

  final FlutterSecureStorage _storage;
  static const String _key = 'vault_chain.device_secret.v1';

  Future<Uint8List> loadOrCreate() async {
    final existing = await _storage.read(key: _key);
    if (existing != null && existing.isNotEmpty) {
      return Uint8List.fromList(base64Decode(existing));
    }
    final secret = _randomBytes(32);
    await _storage.write(key: _key, value: base64Encode(secret));
    return secret;
  }

  Future<void> clear() => _storage.delete(key: _key);

  static Uint8List _randomBytes(int n) => hexToBytes(randomNonce(null, n));
}
