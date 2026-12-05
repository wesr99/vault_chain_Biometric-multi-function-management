import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_config.dart';
import '../core/backup_codec.dart';
import '../core/factors.dart';
import '../core/hash_chain.dart';
import '../core/models.dart';
import '../core/vault_crypto.dart';
import '../core/vault_repository.dart';
import '../core/voice_features.dart';
import '../services/biometric_service.dart';
import '../services/device_secret_store.dart';
import '../services/speech_challenge_service.dart';
import '../services/voice_service.dart';

enum AppStatus { booting, uninitialized, locked, ready }

/// 解锁计划：本次随机抽到的 3 个因子
class UnlockPlan {
  const UnlockPlan({required this.group, required this.factors});
  final CredentialGroup group;
  final List<VaultFactor> factors;
}

/// 已打开的账密组（驻留内存，锁定时清空）
class OpenedGroup {
  const OpenedGroup({required this.group, required this.items, required this.record});
  final CredentialGroup group;
  final List<CredentialItem> items;
  final ChainRecord record;
}

class VaultController extends ChangeNotifier {
  VaultController({
    VaultStorage? storage,
    BiometricService? biometrics,
    VoiceService? voice,
    SpeechChallengeService? speech,
    DeviceSecretStore? deviceSecrets,
    this.autoLockAfter = const Duration(minutes: 2),
    DateTime Function()? now,
  })  : _storageOverride = storage,
        _biometrics = biometrics ?? BiometricService(),
        voice = voice ?? VoiceService(),
        speech = speech ?? SpeechChallengeService(),
        _deviceSecrets = deviceSecrets ?? DeviceSecretStore(),
        _now = now ?? DateTime.now {
    _autoLockTimer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
  }

  final VaultStorage? _storageOverride;
  final BiometricService _biometrics;
  final VoiceService voice;
  final SpeechChallengeService speech;
  final DeviceSecretStore _deviceSecrets;
  final DateTime Function() _now;

  /// 离开前台超过该时长自动锁定
  final Duration autoLockAfter;

  AppStatus status = AppStatus.booting;
  String? lastError;

  VaultRepository? _repo;
  VaultRepository get repo {
    final r = _repo;
    if (r == null) throw StateError('保险库未解锁');
    return r;
  }

  List<int>? _deviceSecret;

  List<VaultFactor> availableFactors = [VaultFactor.key];
  final List<OpenedGroup> opened = [];
  late final Timer _autoLockTimer;
  late DateTime _lastActive;

  bool get isReady => status == AppStatus.ready;
  VaultState get state => repo.state;
  bool get hasVaultFile => _hasVaultFile;
  bool _hasVaultFile = false;

  Future<File> _vaultFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}vault.enc');
  }

  Future<VaultStorage> _storage() async {
    if (_storageOverride != null) return _storageOverride;
    return FileVaultStorage(await _vaultFile());
  }

  /// 启动：加载设备密钥，判断是否已有保险库
  Future<void> bootstrap() async {
    try {
      _deviceSecret = (await _deviceSecrets.loadOrCreate()).toList();
      final storage = await _storage();
      _hasVaultFile = (await storage.read()) != null;
      availableFactors = await _biometrics.availableFactors();
      status = _hasVaultFile ? AppStatus.locked : AppStatus.uninitialized;
      lastError = null;
    } catch (e) {
      lastError = '初始化失败：$e';
      status = AppStatus.uninitialized;
    }
    _lastActive = _now();
    notifyListeners();
  }

  Future<SecretKey> _derive(String passphrase) {
    return VaultCrypto.deriveMasterKey(
      passphrase: passphrase,
      salt: utf8.encode('vault_chain.v1'),
      deviceSecret: _deviceSecret!,
    );
  }

  /// 首次创建：主口令 + 解锁密钥 + 声纹模板（声纹因子启用时模板必填）
  Future<void> createVault({
    required String masterPassphrase,
    required String accessKey,
    List<List<double>>? voiceTemplates,
  }) async {
    if (masterPassphrase.length < 6) throw ArgumentError('主口令至少 6 位');
    if (accessKey.length < 4) throw ArgumentError('解锁密钥至少 4 位');
    if (AppConfig.effectiveFactors.contains(VaultFactor.voice) &&
        (voiceTemplates == null || voiceTemplates.isEmpty)) {
      throw ArgumentError('声音因子已启用，必须先完成声纹注册');
    }
    final key = await _derive(masterPassphrase);
    final keyHex = await VaultCrypto.keyHex(key);
    final repo = VaultRepository(storage: await _storage(), masterKey: key);
    final state = await repo.create(keyCheck: '', accessKeyCheck: '');
    final salt = randomNonce(null, 16);
    state.chainSalt = salt;
    state.keyCheck = VaultCrypto.keyCheckValue(keyHex, salt);
    state.accessKeyCheck = VaultCrypto.accessKeyCheckValue(accessKey, salt);
    if (voiceTemplates != null && voiceTemplates.isNotEmpty) {
      await repo.setVoiceTemplate(VoiceFeatures.mergeTemplates(voiceTemplates));
    } else {
      await repo.save();
    }
    _repo = repo;
    _hasVaultFile = true;
    status = AppStatus.ready;
    _lastActive = _now();
    notifyListeners();
  }

  /// 用主口令解锁保险库
  Future<void> unlock(String masterPassphrase) async {
    final key = await _derive(masterPassphrase);
    final keyHex = await VaultCrypto.keyHex(key);
    final repo = VaultRepository(storage: await _storage(), masterKey: key);
    await repo.load();
    if (repo.state.keyCheck != VaultCrypto.keyCheckValue(keyHex, repo.state.chainSalt)) {
      throw const WrongKeyException();
    }
    _repo = repo;
    opened.clear();
    status = AppStatus.ready;
    _lastActive = _now();
    lastError = null;
    notifyListeners();
  }

  /// 锁定：清空内存中的密钥、明文账密与打开记录
  void lock() {
    _repo = null;
    opened.clear();
    status = _hasVaultFile ? AppStatus.locked : AppStatus.uninitialized;
    notifyListeners();
  }

  void touch() => _lastActive = _now();

  void _tick() {
    if (status != AppStatus.ready) return;
    if (_now().difference(_lastActive) > autoLockAfter) lock();
  }

  @override
  void dispose() {
    _autoLockTimer.cancel();
    voice.dispose();
    speech.dispose();
    super.dispose();
  }

  /// 为某个账密组生成本次随机因子计划（只使用 AppConfig 启用的因子）
  UnlockPlan planUnlock(CredentialGroup group) {
    final pool = AppConfig.filterEnabled(availableFactors);
    final count = pool.length < AppConfig.factorsPerUnlock
        ? pool.length
        : AppConfig.factorsPerUnlock;
    final picked = FactorSelector(count: count).pick(pool);
    return UnlockPlan(group: group, factors: picked);
  }

  /// 当前实际启用的因子
  List<VaultFactor> get activeFactors => AppConfig.filterEnabled(availableFactors);

  /// 执行单个因子验证
  Future<bool> verifyFactor(VaultFactor factor, {String? accessKey}) async {
    touch();
    switch (factor) {
      case VaultFactor.face:
      case VaultFactor.iris:
      case VaultFactor.fingerprint:
        return _biometrics.authenticate(factor);
      case VaultFactor.voice:
        return voice.verify(state.voiceTemplate, state.voiceThreshold);
      case VaultFactor.key:
        if (accessKey == null) return false;
        return VaultCrypto.accessKeyCheckValue(accessKey, state.chainSalt) ==
            state.accessKeyCheck;
    }
  }

  /// 三因子全部通过：生成哈希、写入痕迹、广播链头、解密账密
  Future<OpenedGroup> completeUnlock(UnlockPlan plan) async {
    final record = await repo.openGroup(
      plan.group.id,
      VaultFactor.codesOf(plan.factors),
    );
    final items = await repo.decryptItems(plan.group);
    final openedGroup = OpenedGroup(group: plan.group, items: items, record: record);
    opened.removeWhere((o) => o.group.id == plan.group.id);
    opened.insert(0, openedGroup);
    notifyListeners();
    return openedGroup;
  }

  OpenedGroup? openedOf(String groupId) {
    for (final o in opened) {
      if (o.group.id == groupId) return o;
    }
    return null;
  }

  void closeGroup(String groupId) {
    opened.removeWhere((o) => o.group.id == groupId);
    notifyListeners();
  }

  Future<CredentialGroup> addGroup(String name) async {
    final g = await repo.addGroup(name);
    notifyListeners();
    return g;
  }

  Future<void> saveItems(OpenedGroup openedGroup, List<CredentialItem> items) async {
    await repo.saveItems(openedGroup.group, items);
    final idx = opened.indexOf(openedGroup);
    if (idx >= 0) {
      opened[idx] = OpenedGroup(group: openedGroup.group, items: items, record: openedGroup.record);
    }
    notifyListeners();
  }

  Future<void> reenrollVoice(List<double> template) async {
    await repo.setVoiceTemplate(template);
    notifyListeners();
  }

  /// 导出门禁：随机挑一个“曾经打开过”的账密组，返回它的随机因子计划。
  /// 没有任何组被打开过时返回 null（不允许备份）。
  UnlockPlan? planExportGate() {
    final g = pickOpenedGroupForExport(state);
    if (g == null) return null;
    return planUnlock(g);
  }

  /// 门禁通过：对该组正式执行一次打开（生成新哈希并广播），此哈希即为导出凭证
  Future<ChainRecord> completeExportGate(UnlockPlan plan) =>
      repo.openGroup(plan.group.id, VaultFactor.codesOf(plan.factors));

  /// 用两把密钥加密导出
  Future<Uint8List> buildBackup({
    required ChainRecord proof,
    required String masterPassphrase,
    required String accessKey,
  }) =>
      BackupCodec.encode(
        state: state,
        proof: proof,
        masterPassphrase: masterPassphrase,
        accessKey: accessKey,
      );

  /// 新机导入：解密校验凭证 → 以本机设备密钥重新加密落盘
  Future<void> importBackup(BackupPayload payload, String masterPassphrase) async {
    final key = await _derive(masterPassphrase);
    final keyHex = await VaultCrypto.keyHex(key);
    final repo = VaultRepository(storage: await _storage(), masterKey: key);
    await repo.replaceState(
      payload.state,
      keyCheck: VaultCrypto.keyCheckValue(keyHex, payload.state.chainSalt),
    );
    _repo = repo;
    _hasVaultFile = true;
    opened.clear();
    status = AppStatus.ready;
    _lastActive = _now();
    lastError = null;
    notifyListeners();
  }

  /// 原机销毁：库文件、设备密钥、内存明文、声纹模板全部清除
  Future<void> wipeEverything() async {
    try {
      await _repo?.destroy();
    } catch (_) {}
    await _deviceSecrets.clear();
    _repo = null;
    _deviceSecret = null;
    opened.clear();
    _hasVaultFile = false;
    status = AppStatus.uninitialized;
    notifyListeners();
  }

  /// 初始化 / 导入前的门禁：必须逐一通过所有启用因子
  List<VaultFactor> get gateFactors => activeFactors;

  Future<void> verifyChain() => repo.verifyChain();

  List<ChainRecord> get accessLog => repo.sortedRecords();
}
