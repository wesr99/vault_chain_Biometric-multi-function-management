import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'factors.dart';

/// 加密层：主密钥派生 + AES-256-GCM。
///
/// - 主密钥 = PBKDF2-HMAC-SHA256( 主口令 + 设备绑定密钥, 盐, 120000 轮 )
/// - 账密组层密钥 = HKDF(主密钥, info = 组ID)，每组独立加密，互不可解
class VaultCrypto {
  const VaultCrypto._();

  static const int keyLength = 32;
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int pbkdf2Iterations = 120000;

  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: pbkdf2Iterations,
    bits: keyLength * 8,
  );

  static final Hkdf _hkdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: keyLength,
  );

  static final AesGcm _aes = AesGcm.with256bits();

  /// 生成设备绑定密钥（首次初始化时调用一次，存入系统 Keychain / Keystore）
  static Uint8List newDeviceSecret([int length = 32]) => hexToBytes(randomNonce(null, length));

  static Future<SecretKey> deriveMasterKey({
    required String passphrase,
    required List<int> salt,
    required List<int> deviceSecret,
  }) {
    final secret = <int>[...utf8.encode(passphrase), ...deviceSecret];
    return _pbkdf2.deriveKey(secretKey: SecretKey(secret), nonce: salt);
  }

  static Future<SecretKey> deriveGroupKey({
    required SecretKey masterKey,
    required String groupId,
  }) {
    return _hkdf.deriveKey(
      secretKey: masterKey,
      nonce: <int>[],
      info: utf8.encode('group|$groupId'),
    );
  }

  /// 返回 nonce | ciphertext | mac 的拼接字节
  static Future<Uint8List> encryptString(String plain, SecretKey key) async {
    final box = await _aes.encrypt(utf8.encode(plain), secretKey: key);
    return Uint8List.fromList(box.concatenation());
  }

  static Future<String> decryptString(List<int> data, SecretKey key) async {
    final box = SecretBox.fromConcatenation(data,
        nonceLength: nonceLength, macLength: macLength);
    final plain = await _aes.decrypt(box, secretKey: key);
    return utf8.decode(plain);
  }

  static Future<String> encryptToBase64(String plain, SecretKey key) async =>
      base64Encode(await encryptString(plain, key));

  static Future<String> decryptFromBase64(String b64, SecretKey key) async =>
      decryptString(base64Decode(b64), key);

  /// 用于校验主口令是否正确（不存明文口令）
  static String keyCheckValue(String masterKeyHex, String chainSalt) =>
      sha256Hex('KEYCHECK|$masterKeyHex|$chainSalt');

  /// “密钥输入”因子的校验值（独立解锁密钥，与主口令分开）
  static String accessKeyCheckValue(String accessKey, String chainSalt) =>
      sha256Hex('ACCESS|${sha256Hex(accessKey)}|$chainSalt');

  static Future<String> keyHex(SecretKey key) async =>
      bytesToHex(await key.extractBytes());
}
