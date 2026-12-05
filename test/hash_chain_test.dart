import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:vault_chain/core/factors.dart';
import 'package:vault_chain/core/hash_chain.dart';

void main() {
  const salt = 'salthex';
  final genesis = 'a' * 64;

  group('HashChain', () {
    test('新哈希嵌入上一次哈希片段，且可被重算验证', () {
      final r = HashChain.next(
        prevHash: genesis,
        groupId: 'g1',
        factorCodes: ['face', 'voice', 'key'],
        chainSalt: salt,
        now: DateTime.utc(2026, 12, 3, 10),
        nonce: 'nonce1',
      );
      expect(r.prevSegment, genesis.substring(0, HashChain.segmentLength));
      expect(r.hash, hasLength(64));
      expect(
        HashChain.verifyRecord(prevHash: genesis, record: r, chainSalt: salt),
        isTrue,
      );
    });

    test('缺少上一次哈希片段则无法通过验证', () {
      final r = HashChain.next(
        prevHash: genesis,
        groupId: 'g1',
        factorCodes: ['face'],
        chainSalt: salt,
        nonce: 'n',
      );
      // 伪造：链头被替换成别的哈希
      expect(
        HashChain.verifyRecord(prevHash: 'b' * 64, record: r, chainSalt: salt),
        isFalse,
      );
      // 伪造：篡改因子列表
      final tampered = ChainRecord(
        groupId: r.groupId,
        hash: r.hash,
        prevSegment: r.prevSegment,
        timestampIso: r.timestampIso,
        nonce: r.nonce,
        factorCodes: ['fingerprint'],
      );
      expect(
        HashChain.verifyRecord(prevHash: genesis, record: tampered, chainSalt: salt),
        isFalse,
      );
    });

    test('连续解锁形成链，重放后链头一致', () {
      var head = genesis;
      final records = <ChainRecord>[];
      for (var i = 0; i < 5; i++) {
        final r = HashChain.next(
          prevHash: head,
          groupId: 'g${i % 2}',
          factorCodes: ['face', 'key', 'voice'],
          chainSalt: salt,
          now: DateTime.utc(2026, 12, 3, 10, i),
        );
        records.add(r);
        head = r.hash;
      }
      expect(
        HashChain.replay(genesisHash: genesis, records: records, chainSalt: salt),
        head,
      );
      // 删除中间一条记录 → 链断裂
      final broken = List<ChainRecord>.of(records)..removeAt(2);
      expect(
        () => HashChain.replay(genesisHash: genesis, records: broken, chainSalt: salt),
        throwsA(isA<ChainBrokenException>()),
      );
    });

    test('记录 JSON 往返无损', () {
      final r = HashChain.next(
        prevHash: genesis,
        groupId: 'g1',
        factorCodes: ['face', 'voice', 'key'],
        chainSalt: salt,
        nonce: 'n',
      );
      final back = ChainRecord.fromJson(r.toJson());
      expect(back.hash, r.hash);
      expect(back.prevSegment, r.prevSegment);
      expect(back.factorCodes, r.factorCodes);
    });
  });

  group('FactorSelector', () {
    test('从 5 种可用因子里随机抽 3 种，且不重复', () {
      final all = VaultFactor.values.toList();
      for (var seed = 0; seed < 20; seed++) {
        final picked = const FactorSelector()
            .pick(all, random: Random(seed));
        expect(picked, hasLength(3));
        expect(picked.toSet(), hasLength(3));
        expect(all, containsAll(picked));
      }
    });

    test('可用因子不足 3 种时抛出', () {
      expect(
        () => const FactorSelector().pick([VaultFactor.key, VaultFactor.voice]),
        throwsStateError,
      );
    });

    test('设备只有人脸 + 声音 + 密钥时也能抽满 3 种', () {
      final picked = const FactorSelector()
          .pick([VaultFactor.face, VaultFactor.voice, VaultFactor.key]);
      expect(picked, hasLength(3));
    });
  });
}
