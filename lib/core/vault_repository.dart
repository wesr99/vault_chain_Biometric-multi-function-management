import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'factors.dart';
import 'hash_chain.dart';
import 'models.dart';
import 'vault_crypto.dart';

/// 存储抽象：生产环境写文件，单元测试用内存实现。
abstract class VaultStorage {
  Future<Uint8List?> read();
  Future<void> write(Uint8List bytes);
  Future<void> clear();
}

class FileVaultStorage implements VaultStorage {
  FileVaultStorage(this.file);
  final File file;

  @override
  Future<Uint8List?> read() async {
    if (!await file.exists()) return null;
    return Uint8List.fromList(await file.readAsBytes());
  }

  @override
  Future<void> write(Uint8List bytes) => file.writeAsBytes(bytes, flush: true);

  @override
  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}

class InMemoryVaultStorage implements VaultStorage {
  Uint8List? _bytes;

  @override
  Future<Uint8List?> read() async => _bytes == null ? null : Uint8List.fromList(_bytes!);

  @override
  Future<void> write(Uint8List bytes) async => _bytes = Uint8List.fromList(bytes);

  @override
  Future<void> clear() async => _bytes = null;
}

class WrongKeyException implements Exception {
  const WrongKeyException();
  @override
  String toString() => 'WrongKeyException: 主口令不正确或库文件已损坏';
}

/// 保险库仓库：负责落盘加解密、打开账密组（生成哈希并广播链头）、链完整性校验。
class VaultRepository {
  VaultRepository({required this.storage, required this.masterKey});

  final VaultStorage storage;
  final SecretKey masterKey;
  VaultState? _state;

  VaultState get state {
    final s = _state;
    if (s == null) throw StateError('保险库尚未加载');
    return s;
  }

  bool get isLoaded => _state != null;

  /// 首次创建空保险库
  Future<VaultState> create({
    required String keyCheck,
    required String accessKeyCheck,
    double voiceThreshold = 0.82,
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now().toUtc()).toIso8601String();
    final vaultId = randomNonce(null, 8);
    final salt = randomNonce(null, 16);
    final genesis = HashChain.genesis(vaultId, ts);
    _state = VaultState(
      vaultId: vaultId,
      createdAtIso: ts,
      chainSalt: salt,
      keyCheck: keyCheck,
      accessKeyCheck: accessKeyCheck,
      lastHash: genesis,
      groups: [],
      voiceThreshold: voiceThreshold,
    );
    await save();
    return state;
  }

  /// 用主密钥解密并加载；解密失败视为口令错误
  Future<VaultState> load() async {
    final bytes = await storage.read();
    if (bytes == null) throw const WrongKeyException();
    final String plain;
    try {
      plain = await VaultCrypto.decryptString(bytes, masterKey);
    } on SecretBoxAuthenticationError {
      throw const WrongKeyException();
    }
    _state = VaultState.fromJson(
        Map<String, dynamic>.from(jsonDecode(plain) as Map));
    await verifyChain();
    return state;
  }

  Future<void> save() async {
    final bytes = await VaultCrypto.encryptString(jsonEncode(state.toJson()), masterKey);
    await storage.write(bytes);
  }

  Future<void> destroy() async {
    _state = null;
    await storage.clear();
  }

  /// 从备份恢复：用当前设备派生的主密钥重新落盘
  Future<void> replaceState(VaultState imported, {required String keyCheck}) async {
    imported.keyCheck = keyCheck;
    _state = imported;
    await verifyChain();
    await save();
  }

  /// 从创世哈希重放全部记录，必须与全局链头一致；否则拒绝任何操作。
  Future<void> verifyChain() async {
    final s = state;
    final head = HashChain.replay(
        genesisHash: s.genesisHash, records: s.allRecords, chainSalt: s.chainSalt);
    if (head != s.lastHash) {
      throw ChainBrokenException(
          '全局链头不一致：记录可能被删除或篡改 (期望 $head, 实际 ${s.lastHash})');
    }
    for (final g in s.groups) {
      if (g.chainHead != s.lastHash) {
        throw ChainBrokenException('账密层「${g.name}」未收到最近一次广播，链已断裂');
      }
    }
  }

  /// 打开账密组：链完整 → 生成新哈希（内嵌上次哈希片段）→ 写入本组痕迹 →
  /// 把新链头广播到所有账密层 → 落盘。返回本次记录。
  Future<ChainRecord> openGroup(
    String groupId,
    List<String> factorCodes, {
    DateTime? now,
    String? nonce,
  }) async {
    await verifyChain();
    final s = state;
    final group = s.groupById(groupId);
    if (group == null) throw StateError('账密组不存在: $groupId');
    if (group.chainHead != s.lastHash) {
      throw ChainBrokenException('账密层「${group.name}」链头过期，拒绝打开');
    }
    final record = HashChain.next(
      prevHash: s.lastHash,
      groupId: groupId,
      factorCodes: factorCodes,
      chainSalt: s.chainSalt,
      now: now,
      nonce: nonce,
    );
    group.accessLog.add(record);
    s.lastHash = record.hash;
    for (final g in s.groups) {
      g.chainHead = record.hash; // 广播
    }
    await save();
    return record;
  }

  /// 解密组内账密（每组独立密钥）
  Future<List<CredentialItem>> decryptItems(CredentialGroup group) async {
    if (group.itemsCipher.isEmpty) return [];
    final key = await VaultCrypto.deriveGroupKey(masterKey: masterKey, groupId: group.id);
    final plain = await VaultCrypto.decryptFromBase64(group.itemsCipher, key);
    return decodeItemList(plain);
  }

  Future<void> saveItems(CredentialGroup group, List<CredentialItem> items) async {
    final key = await VaultCrypto.deriveGroupKey(masterKey: masterKey, groupId: group.id);
    group.itemsCipher = await VaultCrypto.encryptToBase64(encodeItemList(items), key);
    await save();
  }

  Future<CredentialGroup> addGroup(String name, {DateTime? now}) async {
    final s = state;
    final g = CredentialGroup(
      id: randomNonce(null, 8),
      name: name,
      createdAtIso: (now ?? DateTime.now().toUtc()).toIso8601String(),
      chainHead: s.lastHash,
      itemsCipher: '',
    );
    s.groups.add(g);
    await save();
    return g;
  }

  Future<void> setVoiceTemplate(List<double> template, {double? threshold}) async {
    state.voiceTemplate = List<double>.unmodifiable(template);
    if (threshold != null) state.voiceThreshold = threshold;
    await save();
  }

  /// 跨组按时间排序的全部访问痕迹
  List<ChainRecord> sortedRecords() {
    final list = state.allRecords.toList()
      ..sort((a, b) => b.time.compareTo(a.time));
    return list;
  }
}
