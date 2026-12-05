import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'factors.dart';
import 'hash_chain.dart';
import 'models.dart';
import 'vault_crypto.dart';

/// 备份导出 / 导入。
///
/// 导出文件 = JSON 外壳（格式、KDF 参数、盐）+ AES-256-GCM 加密的载荷。
/// 载荷 = 保险库状态 + 导出凭证（导出前对某个“曾打开过”的账密组重新验证产生的哈希）。
/// 加密密钥与设备无关：PBKDF2(主口令 + 解锁密钥, 盐)，新机凭两把密钥即可恢复，
/// 恢复后再绑定新机的设备密钥。
class BackupCodec {
  const BackupCodec._();

  static const String format = 'vault_chain.backup.v1';
  static const int iterations = VaultCrypto.pbkdf2Iterations;

  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  );

  static Future<SecretKey> deriveExportKey({
    required String masterPassphrase,
    required String accessKey,
    required List<int> salt,
  }) {
    final secret = <int>[
      ...utf8.encode(masterPassphrase),
      ...utf8.encode('|'),
      ...hexToBytes(sha256Hex(accessKey)),
    ];
    return _pbkdf2.deriveKey(secretKey: SecretKey(secret), nonce: salt);
  }

  /// 组装并加密备份
  static Future<Uint8List> encode({
    required VaultState state,
    required ChainRecord proof,
    required String masterPassphrase,
    required String accessKey,
    DateTime? now,
    List<int>? salt,
  }) async {
    final s = salt ?? hexToBytes(randomNonce(null, 16));
    final key = await deriveExportKey(
        masterPassphrase: masterPassphrase, accessKey: accessKey, salt: s);
    final payload = jsonEncode({
      'state': state.toJson(),
      'proof': proof.toJson(),
      'exportedAtIso': (now ?? DateTime.now().toUtc()).toIso8601String(),
    });
    final cipher = await VaultCrypto.encryptString(payload, key);
    final outer = jsonEncode({
      'format': format,
      'kdf': 'pbkdf2-sha256',
      'iterations': iterations,
      'salt': bytesToHex(s),
      'cipher': base64Encode(cipher),
    });
    return Uint8List.fromList(utf8.encode(outer));
  }

  /// 解密备份并校验导出凭证；任何不符抛出 [BackupException]
  static Future<BackupPayload> decode({
    required Uint8List bytes,
    required String masterPassphrase,
    required String accessKey,
  }) async {
    Map<String, dynamic> outer;
    try {
      outer = Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
    } catch (_) {
      throw const BackupException('不是有效的备份文件');
    }
    if (outer['format'] != format) {
      throw BackupException('备份文件格式不匹配（${outer['format']}）');
    }
    final salt = hexToBytes(outer['salt'] as String);
    final key = await deriveExportKey(
        masterPassphrase: masterPassphrase, accessKey: accessKey, salt: salt);
    final String payloadJson;
    try {
      payloadJson = await VaultCrypto.decryptString(base64Decode(outer['cipher'] as String), key);
    } on SecretBoxAuthenticationError {
      throw const BackupException('主口令或解锁密钥不正确，无法解密备份');
    } on Exception {
      throw const BackupException('备份文件已损坏');
    }
    final payload = Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);
    final state = VaultState.fromJson(Map<String, dynamic>.from(payload['state'] as Map));
    final proof = ChainRecord.fromJson(Map<String, dynamic>.from(payload['proof'] as Map));
    verifyProof(state: state, proof: proof);
    return BackupPayload(
      state: state,
      proof: proof,
      exportedAt: DateTime.parse(payload['exportedAtIso'] as String),
    );
  }

  /// 导出凭证必须是链上最后一条记录，且来自一个“之前就打开过”的账密组
  static void verifyProof({required VaultState state, required ChainRecord proof}) {
    final group = state.groupById(proof.groupId);
    if (group == null) {
      throw const BackupException('导出凭证指向不存在的账密组');
    }
    if (group.accessLog.length < 2) {
      throw const BackupException('导出凭证所对应的账密组此前从未被打开过');
    }
    if (proof.hash != state.lastHash) {
      throw const BackupException('导出凭证不是当前链头');
    }
    String head;
    try {
      head = HashChain.replay(
          genesisHash: state.genesisHash, records: state.allRecords, chainSalt: state.chainSalt);
    } on ChainBrokenException catch (e) {
      throw BackupException('备份中的哈希链无法完整重放：${e.message}');
    }
    if (head != state.lastHash) {
      throw const BackupException('备份中的哈希链无法完整重放');
    }
    final latest = state.allRecords.reduce((a, b) => a.time.isAfter(b.time) ? a : b);
    if (latest.hash != proof.hash) {
      throw const BackupException('导出凭证不是最近一次解锁产生的哈希');
    }
  }
}

class BackupPayload {
  const BackupPayload({required this.state, required this.proof, required this.exportedAt});
  final VaultState state;
  final ChainRecord proof;
  final DateTime exportedAt;
}

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 导出前随机挑选一个“曾打开过”的账密组（至少有 1 条痕迹）
CredentialGroup? pickOpenedGroupForExport(VaultState state, {Random? random}) {
  final opened = state.groups.where((g) => g.accessLog.isNotEmpty).toList();
  if (opened.isEmpty) return null;
  return opened[(random ?? Random.secure()).nextInt(opened.length)];
}
