import 'factors.dart';

/// 一次成功解锁产生的链上记录（使用痕迹）。
class ChainRecord {
  const ChainRecord({
    required this.groupId,
    required this.hash,
    required this.prevSegment,
    required this.timestampIso,
    required this.nonce,
    required this.factorCodes,
  });

  final String groupId;

  /// 本次解锁产生的完整哈希 H_n
  final String hash;

  /// 生成时嵌入的“上一次哈希片段”（前 16 个十六进制字符）
  final String prevSegment;
  final String timestampIso;
  final String nonce;
  final List<String> factorCodes;

  Map<String, dynamic> toJson() => {
        'groupId': groupId,
        'hash': hash,
        'prevSegment': prevSegment,
        'timestampIso': timestampIso,
        'nonce': nonce,
        'factorCodes': factorCodes,
      };

  factory ChainRecord.fromJson(Map<String, dynamic> json) => ChainRecord(
        groupId: json['groupId'] as String,
        hash: json['hash'] as String,
        prevSegment: json['prevSegment'] as String,
        timestampIso: json['timestampIso'] as String,
        nonce: json['nonce'] as String,
        factorCodes: (json['factorCodes'] as List).cast<String>(),
      );

  DateTime get time => DateTime.parse(timestampIso);
}

/// 链被破坏（记录被删改、分组层记录的链头与全局链头不一致）。
class ChainBrokenException implements Exception {
  const ChainBrokenException(this.message);
  final String message;

  @override
  String toString() => 'ChainBrokenException: $message';
}

/// 哈希链：每次解锁的哈希必须嵌入上一次哈希的片段，否则无法打开账密组。
///
///   H_n = SHA-256( seg(H_{n-1}) | groupId | timestamp | nonce | factors | chainSalt )
///
/// 所有账密组层在每次解锁后都会被“广播”写入新的链头（H_n）。
class HashChain {
  const HashChain._();

  /// 从上一次哈希中截取的片段长度（十六进制字符数）
  static const int segmentLength = 16;

  static String genesis(String vaultId, String createdAtIso) =>
      sha256Hex('GENESIS|$vaultId|$createdAtIso');

  static String segmentOf(String hash) {
    if (hash.length < segmentLength) {
      throw ArgumentError('哈希长度不足，无法截取片段: $hash');
    }
    return hash.substring(0, segmentLength);
  }

  static String compute({
    required String prevHash,
    required String groupId,
    required String timestampIso,
    required String nonce,
    required List<String> factorCodes,
    required String chainSalt,
  }) {
    final input = '${segmentOf(prevHash)}|$groupId|$timestampIso|$nonce|'
        '${factorCodes.join(',')}|$chainSalt';
    return sha256Hex(input);
  }

  /// 生成新记录（解锁成功时调用）
  static ChainRecord next({
    required String prevHash,
    required String groupId,
    required List<String> factorCodes,
    required String chainSalt,
    DateTime? now,
    String? nonce,
  }) {
    final ts = (now ?? DateTime.now().toUtc()).toIso8601String();
    final n = nonce ?? randomNonce();
    final hash = compute(
      prevHash: prevHash,
      groupId: groupId,
      timestampIso: ts,
      nonce: n,
      factorCodes: factorCodes,
      chainSalt: chainSalt,
    );
    return ChainRecord(
      groupId: groupId,
      hash: hash,
      prevSegment: segmentOf(prevHash),
      timestampIso: ts,
      nonce: n,
      factorCodes: List.unmodifiable(factorCodes),
    );
  }

  /// 校验单条记录：重算哈希一致，且 prevSegment 确实等于上一哈希的片段。
  static bool verifyRecord({
    required String prevHash,
    required ChainRecord record,
    required String chainSalt,
  }) {
    if (record.prevSegment != segmentOf(prevHash)) return false;
    final recomputed = compute(
      prevHash: prevHash,
      groupId: record.groupId,
      timestampIso: record.timestampIso,
      nonce: record.nonce,
      factorCodes: record.factorCodes,
      chainSalt: chainSalt,
    );
    return recomputed == record.hash;
  }

  /// 从创世哈希开始按时间顺序重放全部记录，得到理论上应得的链头。
  /// 任何记录被删除或篡改，重放结果都会与存储的链头不一致。
  static String replay({
    required String genesisHash,
    required Iterable<ChainRecord> records,
    required String chainSalt,
  }) {
    final sorted = records.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    var head = genesisHash;
    for (final r in sorted) {
      if (!verifyRecord(prevHash: head, record: r, chainSalt: chainSalt)) {
        throw ChainBrokenException(
            '记录无法衔接：组 ${r.groupId} @ ${r.timestampIso}');
      }
      head = r.hash;
    }
    return head;
  }
}
