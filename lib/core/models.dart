import 'dart:convert';

import 'hash_chain.dart';

String encodeItemList(List<CredentialItem> items) =>
    jsonEncode(items.map((e) => e.toJson()).toList());

List<CredentialItem> decodeItemList(String json) =>
    (jsonDecode(json) as List)
        .map((e) => CredentialItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

/// 单条账号密码（仅解锁后解密驻留内存，不单独落盘）
class CredentialItem {
  const CredentialItem({
    required this.id,
    required this.title,
    this.username = '',
    this.password = '',
    this.uri = '',
    this.note = '',
  });

  final String id;
  final String title;
  final String username;
  final String password;
  final String uri;
  final String note;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'username': username,
        'password': password,
        'uri': uri,
        'note': note,
      };

  factory CredentialItem.fromJson(Map<String, dynamic> json) => CredentialItem(
        id: json['id'] as String,
        title: json['title'] as String,
        username: (json['username'] ?? '') as String,
        password: (json['password'] ?? '') as String,
        uri: (json['uri'] ?? '') as String,
        note: (json['note'] ?? '') as String,
      );

  CredentialItem copyWith({
    String? title,
    String? username,
    String? password,
    String? uri,
    String? note,
  }) =>
      CredentialItem(
        id: id,
        title: title ?? this.title,
        username: username ?? this.username,
        password: password ?? this.password,
        uri: uri ?? this.uri,
        note: note ?? this.note,
      );
}

/// 账密组 = 一个独立锁定的“账密层”。
class CredentialGroup {
  CredentialGroup({
    required this.id,
    required this.name,
    required this.createdAtIso,
    required this.chainHead,
    required this.itemsCipher,
    List<ChainRecord> accessLog = const [],
  }) : accessLog = List<ChainRecord>.of(accessLog);

  final String id;
  String name;
  final String createdAtIso;

  /// 最近一次被广播写入的链头（打开时必须等于全局 lastHash）
  String chainHead;

  /// 组内账密（用组密钥 AES-GCM 加密后的 base64）
  String itemsCipher;

  /// 本组被打开/查看的痕迹记录
  final List<ChainRecord> accessLog;

  ChainRecord? get lastAccess {
    if (accessLog.isEmpty) return null;
    final sorted = accessLog.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    return sorted.last;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAtIso': createdAtIso,
        'chainHead': chainHead,
        'itemsCipher': itemsCipher,
        'accessLog': accessLog.map((r) => r.toJson()).toList(),
      };

  factory CredentialGroup.fromJson(Map<String, dynamic> json) =>
      CredentialGroup(
        id: json['id'] as String,
        name: json['name'] as String,
        createdAtIso: json['createdAtIso'] as String,
        chainHead: json['chainHead'] as String,
        itemsCipher: json['itemsCipher'] as String,
        accessLog: ((json['accessLog'] ?? []) as List)
            .map((e) =>
                ChainRecord.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// 整个保险库的持久化状态（整体 AES-256-GCM 加密后落盘）。
class VaultState {
  VaultState({
    required this.vaultId,
    required this.createdAtIso,
    required this.chainSalt,
    required this.keyCheck,
    required this.accessKeyCheck,
    required this.lastHash,
    required List<CredentialGroup> groups,
    this.voiceTemplate = const [],
    this.voiceThreshold = 0.82,
  }) : groups = List<CredentialGroup>.of(groups);

  final String vaultId;
  final String createdAtIso;

  /// 仅存于加密库内的链盐，参与每一次哈希计算
  String chainSalt;

  /// sha256(主密钥 | 链盐)，用于校验主口令
  String keyCheck;

  /// sha256('ACCESS' | 解锁密钥 | 链盐)，用于“密钥输入”因子（独立于主口令）
  String accessKeyCheck;

  /// 当前全局链头
  String lastHash;

  final List<CredentialGroup> groups;

  /// 声纹注册模板（mel 频谱均值向量，归一化后）
  List<double> voiceTemplate;

  /// 声纹余弦相似度阈值
  double voiceThreshold;

  String get genesisHash => HashChain.genesis(vaultId, createdAtIso);

  CredentialGroup? groupById(String id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  Iterable<ChainRecord> get allRecords =>
      groups.expand((g) => g.accessLog);

  Map<String, dynamic> toJson() => {
        'vaultId': vaultId,
        'createdAtIso': createdAtIso,
        'chainSalt': chainSalt,
        'keyCheck': keyCheck,
        'accessKeyCheck': accessKeyCheck,
        'lastHash': lastHash,
        'voiceTemplate': voiceTemplate,
        'voiceThreshold': voiceThreshold,
        'groups': groups.map((g) => g.toJson()).toList(),
      };

  factory VaultState.fromJson(Map<String, dynamic> json) => VaultState(
        vaultId: json['vaultId'] as String,
        createdAtIso: json['createdAtIso'] as String,
        chainSalt: json['chainSalt'] as String,
        keyCheck: json['keyCheck'] as String,
        accessKeyCheck: json['accessKeyCheck'] as String,
        lastHash: json['lastHash'] as String,
        voiceTemplate: ((json['voiceTemplate'] ?? []) as List)
            .map((e) => (e as num).toDouble())
            .toList(),
        voiceThreshold: ((json['voiceThreshold'] ?? 0.82) as num).toDouble(),
        groups: ((json['groups'] ?? []) as List)
            .map((e) =>
                CredentialGroup.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}
