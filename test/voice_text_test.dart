import 'package:flutter_test/flutter_test.dart';
import 'package:vault_chain/core/voice_text.dart';

void main() {
  test('挑战短语复述匹配', () {
    expect(VoiceText.matches('链锁账密保护我的私密信息', '链锁账密保护我的私密信息'), isTrue);
    expect(VoiceText.matches('链锁账密，保护我的私密信息。', '链锁账密保护我的私密信息'), isTrue);
    // 识别漏了几个字仍可通过
    expect(VoiceText.matches('链锁账密保护我的信息', '链锁账密保护我的私密信息'), isTrue);
    // 完全不同的句子不通过
    expect(VoiceText.matches('今天天气不错', '链锁账密保护我的私密信息'), isFalse);
    expect(VoiceText.matches('', '链锁账密保护我的私密信息'), isFalse);
  });

  test('相似度范围', () {
    expect(VoiceText.similarity('abc', 'abc'), 1);
    expect(VoiceText.similarity('abc', ''), 0);
    expect(VoiceText.similarity('abcdef', 'abcgef'), closeTo(5 / 6, 1e-9));
  });
}
