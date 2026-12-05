import 'dart:math' as math;
import 'dart:typed_data';

/// 轻量声纹特征（纯 Dart，可单元测试）。
///
/// 流程：16kHz 单声道 PCM → 预加重 → 25ms 帧 / 10ms 步长 + 汉宁窗 →
/// 512 点 FFT → 26 带 Mel 滤波器组 → 取对数能量 → 丢掉静音帧 →
/// 对时间求 均值 + 标准差 → 归一化为定长向量。
///
/// 精度说明：这是 MVP 级“软因子”，能可靠区分明显不同的声音，
/// 但不等同于商用声纹识别；正式版建议换用端侧 ONNX 声纹模型。
class VoiceFeatures {
  const VoiceFeatures._();

  static const int sampleRate = 16000;
  static const int frameSize = 400; // 25 ms
  static const int frameStep = 160; // 10 ms
  static const int fftSize = 512;
  static const int melBands = 26;

  /// 特征向量维度 = 均值 + 标准差
  static int get dimension => melBands * 2;

  /// 解析 16-bit PCM 单声道 WAV（RIFF），返回 [-1, 1] 浮点采样。
  /// 非 PCM16 或多声道输入会抛 [FormatException]。
  static List<double> parseWavPcm16(Uint8List bytes) {
    if (bytes.length < 44 ||
        String.fromCharCodes(bytes, 0, 4) != 'RIFF' ||
        String.fromCharCodes(bytes, 8, 12) != 'WAVE') {
      throw const FormatException('不是有效的 WAV 文件');
    }
    var offset = 12;
    int channels = 1;
    int bitsPerSample = 16;
    int? dataOffset;
    int? dataLength;
    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes, offset, offset + 4);
      final size = ByteData.sublistView(bytes, offset + 4, offset + 8)
          .getUint32(0, Endian.little);
      final body = offset + 8;
      if (id == 'fmt ') {
        final fmt = ByteData.sublistView(bytes, body, body + size);
        channels = fmt.getUint16(2, Endian.little);
        bitsPerSample = fmt.getUint16(14, Endian.little);
      } else if (id == 'data') {
        dataOffset = body;
        dataLength = math.min(size, bytes.length - body);
        break;
      }
      offset = body + size + (size.isOdd ? 1 : 0);
    }
    if (dataOffset == null || dataLength == null) {
      throw const FormatException('WAVE 文件缺少 data 块');
    }
    if (channels != 1 || bitsPerSample != 16) {
      throw FormatException('仅支持 16-bit 单声道 PCM，当前 channels=$channels bits=$bitsPerSample');
    }
    final bd = ByteData.sublistView(bytes, dataOffset, dataOffset + dataLength);
    final n = dataLength ~/ 2;
    final out = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  /// 从采样提取归一化特征向量
  static List<double> extract(List<double> samples) {
    if (samples.length < frameSize * 3) {
      throw ArgumentError('录音过短，至少需要 ${frameSize * 3} 个采样点');
    }
    final pre = List<double>.of(samples);
    for (var i = pre.length - 1; i > 0; i--) {
      pre[i] = pre[i] - 0.97 * pre[i - 1];
    }

    final window = _hann(frameSize);
    final melFilters = _melFilterbank();
    final re = List<double>.filled(fftSize, 0);
    final im = List<double>.filled(fftSize, 0);
    final frames = <List<double>>[];
    final energies = <double>[];

    for (var start = 0; start + frameSize <= pre.length; start += frameStep) {
      var energy = 0.0;
      re.fillRange(0, fftSize, 0);
      im.fillRange(0, fftSize, 0);
      for (var i = 0; i < frameSize; i++) {
        final v = pre[start + i] * window[i];
        re[i] = v;
        energy += v * v;
      }
      _fftInPlace(re, im);
      final power = List<double>.filled(fftSize ~/ 2, 0);
      for (var k = 0; k < power.length; k++) {
        power[k] = re[k] * re[k] + im[k] * im[k];
      }
      final mel = List<double>.filled(melBands, 0);
      for (var m = 0; m < melBands; m++) {
        var sum = 0.0;
        final f = melFilters[m];
        for (final e in f.entries) {
          sum += e.value * power[e.key];
        }
        mel[m] = math.log(sum + 1e-10);
      }
      frames.add(mel);
      energies.add(energy);
    }

    // 丢掉能量低于峰值 10% 的静音帧
    final maxE = energies.reduce(math.max);
    final kept = <List<double>>[];
    for (var i = 0; i < frames.length; i++) {
      if (energies[i] > maxE * 0.10) kept.add(frames[i]);
    }
    if (kept.isEmpty) kept.addAll(frames);

    final mean = List<double>.filled(melBands, 0);
    final std = List<double>.filled(melBands, 0);
    for (var m = 0; m < melBands; m++) {
      var s = 0.0;
      for (final f in kept) {
        s += f[m];
      }
      final mu = s / kept.length;
      var v = 0.0;
      for (final f in kept) {
        v += (f[m] - mu) * (f[m] - mu);
      }
      mean[m] = mu;
      std[m] = math.sqrt(v / kept.length);
    }
    return normalize([...mean, ...std]);
  }

  static List<double> normalize(List<double> v) {
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = math.sqrt(norm);
    if (norm < 1e-12) return List<double>.of(v);
    return v.map((x) => x / norm).toList();
  }

  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.length != b.length) {
      throw ArgumentError('向量维度不一致: ${a.length} vs ${b.length}');
    }
    var dot = 0.0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
    }
    return dot; // 两向量均已归一化
  }

  /// 多次注册取平均后再归一化
  static List<double> mergeTemplates(Iterable<List<double>> templates) {
    final list = templates.toList();
    if (list.isEmpty) return List.filled(dimension, 0.0);
    final out = List<double>.filled(list.first.length, 0);
    for (final t in list) {
      for (var i = 0; i < out.length; i++) {
        out[i] += t[i];
      }
    }
    for (var i = 0; i < out.length; i++) {
      out[i] /= list.length;
    }
    return normalize(out);
  }

  static List<double> _hann(int n) =>
      List<double>.generate(n, (i) => 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)));

  static double _hzToMel(double hz) => 2595 * math.log(1 + hz / 700);
  static double _melToHz(double mel) => 700 * (math.pow(10, mel / 2595) - 1);

  static List<Map<int, double>> _melFilterbank() {
    final fMin = 0.0;
    final fMax = sampleRate / 2;
    final melMin = _hzToMel(fMin);
    final melMax = _hzToMel(fMax);
    final centers = List<double>.generate(melBands + 2, (i) {
      final mel = melMin + (melMax - melMin) * i / (melBands + 1);
      return _melToHz(mel) / (sampleRate / fftSize); // 转为 FFT bin 坐标
    });
    final filters = <Map<int, double>>[];
    for (var m = 1; m <= melBands; m++) {
      final left = centers[m - 1];
      final mid = centers[m];
      final right = centers[m + 1];
      final f = <int, double>{};
      for (var k = left.ceil(); k <= right.floor(); k++) {
        if (k < 0 || k >= fftSize ~/ 2) continue;
        double w;
        if (k <= mid) {
          w = (k - left) / (mid - left);
        } else {
          w = (right - k) / (right - mid);
        }
        if (w > 0) f[k] = w;
      }
      filters.add(f);
    }
    return filters;
  }

  /// 就地迭代 radix-2 FFT
  static void _fftInPlace(List<double> re, List<double> im) {
    final n = re.length;
    var j = 0;
    for (var i = 1; i < n; i++) {
      var bit = n >> 1;
      for (; j & bit != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        var t = re[i];
        re[i] = re[j];
        re[j] = t;
        t = im[i];
        im[i] = im[j];
        im[j] = t;
      }
    }
    for (var len = 2; len <= n; len <<= 1) {
      final ang = -2 * math.pi / len;
      final wRe = math.cos(ang);
      final wIm = math.sin(ang);
      for (var i = 0; i < n; i += len) {
        var curRe = 1.0;
        var curIm = 0.0;
        for (var k = 0; k < len ~/ 2; k++) {
          final uRe = re[i + k];
          final uIm = im[i + k];
          final vRe = re[i + k + len ~/ 2] * curRe - im[i + k + len ~/ 2] * curIm;
          final vIm = re[i + k + len ~/ 2] * curIm + im[i + k + len ~/ 2] * curRe;
          re[i + k] = uRe + vRe;
          im[i + k] = uIm + vIm;
          re[i + k + len ~/ 2] = uRe - vRe;
          im[i + k + len ~/ 2] = uIm - vIm;
          final nRe = curRe * wRe - curIm * wIm;
          curIm = curRe * wIm + curIm * wRe;
          curRe = nRe;
        }
      }
    }
  }
}
