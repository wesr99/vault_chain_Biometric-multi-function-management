import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vault_chain/core/backup_codec.dart';
import 'package:vault_chain/core/hash_chain.dart';
import 'package:vault_chain/core/models.dart';
import 'package:vault_chain/core/vault_repository.dart';
import 'package:vault_chain/core/vault_crypto.dart';

/// 构造一个有 2 个组、其中 1 个被打开过 2 次的保险库
Future<VaultRepository> _repoWithHistory() async {
  final key = await VaultCrypto.deriveMasterKey(
      passphrase: 'pw', salt: [1], deviceSecret: [2]);
  final keyHex = await VaultCrypto.keyHex(key);
  final repo = VaultRepository(storage: InMemoryVaultStorage(), masterKey: key);
  final s = await repo.create(keyCheck: '', accessKeyCheck: '');
  s.chainSalt = 'salt';
  s.keyCheck = VaultCrypto.keyCheckValue(keyHex, 'salt');
  s.accessKeyCheck = VaultCrypto.accessKeyCheckValue('1234', 'salt');
  await repo.save();
  final a = await repo.addGroup('曾打开');
  await repo.addGroup('从未打开');
  await repo.openGroup(a.id, ['face', 'voice', 'key'], nonce: 'n1');
  await repo.openGroup(a.id, ['fingerprint', 'voice', 'key'], nonce: 'n2');
  return repo;
}

void main() {
  test('导出凭证只能来自“曾打开过”的组', () async {
    final repo = await _repoWithHistory();
    final picked = pickOpenedGroupForExport(repo.state, random: Random(1));
    expect(picked, isNotNull);
    expect(picked!.accessLog, isNotEmpty);
    // 没有任何组被打开过 → 不可备份
    final fresh = VaultState(
        vaultId: 'v', createdAtIso: 't', chainSalt: 's', keyCheck: 'k', accessKeyCheck: 'a',
        lastHash: 'h', groups: []);
    expect(pickOpenedGroupForExport(fresh), isNull);
  });

  test('备份加密导出 → 新机用两把密钥解密 → 凭证校验通过', () async {
    final repo = await _repoWithHistory();
    final group = pickOpenedGroupForExport(repo.state, random: Random(0))!;
    // 导出前的门禁：再打开一次，生成凭证
    final proof = await repo.openGroup(group.id, ['face', 'voice', 'key'], nonce: 'export');
    final bytes = await BackupCodec.encode(
      state: repo.state,
      proof: proof,
      masterPassphrase: 'master-pw',
      accessKey: '1234',
    );
    expect(String.fromCharCodes(bytes), isNot(contains('曾打开')));
    expect(String.fromCharCodes(bytes), startsWith('{"format":"vault_chain.backup.v1"'));

    final payload = await BackupCodec.decode(
        bytes: bytes, masterPassphrase: 'master-pw', accessKey: '1234');
    expect(payload.state.groups, hasLength(2));
    expect(payload.state.lastHash, repo.state.lastHash);
    expect(payload.proof.hash, proof.hash);
    // 哈希链在备份里可完整重放
    expect(
      HashChain.replay(
          genesisHash: payload.state.genesisHash,
          records: payload.state.allRecords,
          chainSalt: payload.state.chainSalt),
      payload.state.lastHash,
    );
  });

  test('密钥错误 / 文件被篡改 → 拒绝', () async {
    final repo = await _repoWithHistory();
    final group = pickOpenedGroupForExport(repo.state, random: Random(0))!;
    final proof = await repo.openGroup(group.id, ['face', 'voice', 'key'], nonce: 'export');
    final bytes = await BackupCodec.encode(
        state: repo.state, proof: proof, masterPassphrase: 'master-pw', accessKey: '1234');

    expect(
      () => BackupCodec.decode(bytes: bytes, masterPassphrase: 'wrong', accessKey: '1234'),
      throwsA(isA<BackupException>()),
    );
    expect(
      () => BackupCodec.decode(bytes: bytes, masterPassphrase: 'master-pw', accessKey: '0000'),
      throwsA(isA<BackupException>()),
    );
    final tampered = Uint8List.fromList(bytes);
    tampered[tampered.length - 10] ^= 0x01;
    expect(
      () => BackupCodec.decode(bytes: tampered, masterPassphrase: 'master-pw', accessKey: '1234'),
      throwsA(isA<BackupException>()),
    );
    expect(
      () => BackupCodec.decode(
          bytes: Uint8List.fromList('garbage'.codeUnits),
          masterPassphrase: 'master-pw',
          accessKey: '1234'),
      throwsA(isA<BackupException>()),
    );
  });

  test('凭证不是链头 / 组此前未打开过 / 链被删记录 → 拒绝', () async {
    final repo = await _repoWithHistory();
    final group = pickOpenedGroupForExport(repo.state, random: Random(0))!;
    final proof = await repo.openGroup(group.id, ['face', 'voice', 'key'], nonce: 'export');

    // 用旧记录冒充凭证
    final old = group.accessLog.first;
    expect(() => BackupCodec.verifyProof(state: repo.state, proof: old),
        throwsA(isA<BackupException>()));

    // 伪造一个“从未打开过”的组只有一条记录的凭证
    final never = repo.state.groups.firstWhere((g) => g.accessLog.isEmpty);
    never.accessLog.add(proof);
    expect(() => BackupCodec.verifyProof(state: repo.state, proof: proof),
        throwsA(anything));
    never.accessLog.remove(proof);

    // 删除中间记录
    group.accessLog.removeAt(1);
    expect(() => BackupCodec.verifyProof(state: repo.state, proof: proof),
        throwsA(isA<BackupException>()));
  });

  test('新机导入：用新设备密钥重新落盘，链继续延续', () async {
    final repo = await _repoWithHistory();
    final group = pickOpenedGroupForExport(repo.state, random: Random(0))!;
    final proof = await repo.openGroup(group.id, ['face', 'voice', 'key'], nonce: 'export');
    final bytes = await BackupCodec.encode(
        state: repo.state, proof: proof, masterPassphrase: 'master-pw', accessKey: '1234');
    final payload = await BackupCodec.decode(
        bytes: bytes, masterPassphrase: 'master-pw', accessKey: '1234');

    // 新机：不同设备密钥
    final newKey = await VaultCrypto.deriveMasterKey(
        passphrase: 'master-pw', salt: [1], deviceSecret: [99]);
    final newRepo = VaultRepository(storage: InMemoryVaultStorage(), masterKey: newKey);
    final newHex = await VaultCrypto.keyHex(newKey);
    await newRepo.replaceState(payload.state,
        keyCheck: VaultCrypto.keyCheckValue(newHex, payload.state.chainSalt));
    await newRepo.verifyChain();
    final headBefore = payload.state.lastHash;
    // 导入后继续打开 → 新哈希嵌入导入时的链头
    final rec = await newRepo.openGroup(group.id, ['face', 'voice', 'key'], nonce: 'after-import');
    expect(rec.prevSegment, headBefore.substring(0, 16));
    expect(rec.prevSegment, isNot(newRepo.state.lastHash.substring(0, 16)));
  });
}
