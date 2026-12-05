import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'dart:convert';

/// 五种解锁因子。瞳孔(iris) 在主流手机上没有开放 API，按约定降级为
/// “系统强生物识别”，与人脸/指纹同走 local_auth，但作为独立因子参与随机组合。
enum VaultFactor {
  face('人脸扫描', 'face'),
  iris('瞳孔扫描', 'iris'),
  fingerprint('指纹扫描', 'fingerprint'),
  voice('声音扫描', 'voice'),
  key('密钥输入', 'key');

  const VaultFactor(this.label, this.code);

  /// 界面展示名
  final String label;

  /// 持久化 / 哈希输入用的短码
  final String code;

  static VaultFactor fromCode(String code) =>
      VaultFactor.values.firstWhere((f) => f.code == code,
          orElse: () => throw ArgumentError('未知因子: $code'));

  static List<String> codesOf(Iterable<VaultFactor> factors) =>
      factors.map((f) => f.code).toList(growable: false);

  /// 是否由系统生物识别完成（人脸 / 瞳孔降级 / 指纹）
  bool get isSystemBiometric =>
      this == VaultFactor.face ||
      this == VaultFactor.iris ||
      this == VaultFactor.fingerprint;
}

/// 从设备“当前可用”的因子里随机抽取固定数量（默认 3 种）。
///
/// 使用 [Random.secure] 保证不可预测；测试可注入确定性 [random]。
class FactorSelector {
  const FactorSelector({this.count = 3});

  final int count;

  List<VaultFactor> pick(List<VaultFactor> available, {Random? random}) {
    if (available.length < count) {
      throw StateError(
          '设备可用因子不足：需要 $count 种，当前仅 ${available.length} 种 '
          '(${VaultFactor.codesOf(available).join(',')})');
    }
    final pool = List<VaultFactor>.of(available);
    pool.shuffle(random ?? Random.secure());
    final picked = pool.take(count).toList(growable: false);
    picked.sort((a, b) => a.index.compareTo(b.index));
    return picked;
  }
}

String sha256Hex(String input) => sha256.convert(utf8.encode(input)).toString();

String bytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// 密码学安全的随机 nonce（默认 16 字节）
String randomNonce([Random? random, int bytes = 16]) {
  final r = random ?? Random.secure();
  return bytesToHex(List<int>.generate(bytes, (_) => r.nextInt(256)));
}
