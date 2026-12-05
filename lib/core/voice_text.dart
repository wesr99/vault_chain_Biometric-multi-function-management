/// 挑战短语与文本相似度（纯 Dart，可测试）
class VoiceText {
  const VoiceText._();

  static const List<String> challengePhrases = [
    '链锁账密保护我的私密信息',
    '今天的哈希已经广播到所有账密层',
    '请打开我上一次查看过的那一组',
    '指纹人脸和密钥缺一不可',
    '痕迹无法删除只能继续延伸',
    '随机抽取三种因子逐一验证',
    '本机数据绝不离开这部手机',
    '每一次解锁都会留下新的哈希',
    '账密层锁定时任何人无法查看',
    '验证通过之后才会生成使用痕迹',
  ];

  /// 去掉标点与空白后的字符级相似度（0~1）。
  /// 用最长公共子序列衡量，避免把“同音不同字”整体判错。
  static double similarity(String a, String b) {
    final x = _normalize(a);
    final y = _normalize(b);
    if (x.isEmpty || y.isEmpty) return 0;
    if (x == y) return 1;
    final lcs = _lcs(x, y);
    return 2 * lcs / (x.length + y.length);
  }

  /// 识别结果是否足以证明“复述了挑战短语”
  static bool matches(String heard, String expected, {double threshold = 0.6}) =>
      similarity(heard, expected) >= threshold;

  static String _normalize(String s) => s
      .replaceAll(RegExp(r"""[\s，。！？、,.!?;；：:“”"'‘’（）()《》<>\-—_]"""), '');

  static int _lcs(String a, String b) {
    final m = a.length, n = b.length;
    var prev = List<int>.filled(n + 1, 0);
    var cur = List<int>.filled(n + 1, 0);
    for (var i = 1; i <= m; i++) {
      for (var j = 1; j <= n; j++) {
        cur[j] = a[i - 1] == b[j - 1]
            ? prev[j - 1] + 1
            : (prev[j] > cur[j - 1] ? prev[j] : cur[j - 1]);
      }
      final t = prev;
      prev = cur;
      cur = t;
    }
    return prev[n];
  }
}
