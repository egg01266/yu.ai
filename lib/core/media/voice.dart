import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// 一段刚录好的语音。
class VoiceClip {
  final String path;

  /// 录音时长（毫秒）。发消息时随附件上送，收端直接用它显示，
  /// 不再各自按文件名或码率估算——那样两端会显示成两个数字。
  final int durationMs;

  const VoiceClip({required this.path, required this.durationMs});

  /// 四舍五入到秒；下限 1 秒，避免 0 秒气泡。
  int get seconds => (durationMs / 1000).round().clamp(1, 1 << 30);

  int get bytes {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return 0;
    }
  }
}

/// OGG(Opus) 录音：48 kHz 单声道 64 kbps，中等音质，最长 10 分钟。
class VoiceRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  String? _path;
  DateTime? _startedAt;

  /// 长语音上限：10 分钟（产品主打特性，不缩短）。
  static const int maxMillis = 10 * 60 * 1000;

  bool get recording => _startedAt != null;

  Future<void> start() async {
    if (_startedAt != null) return;
    if (!await _recorder.hasPermission()) {
      throw const FormatException('没有麦克风权限：到系统设置里给 OctChat Plus 开一下');
    }
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.ogg';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.opus,
        bitRate: 64000,
        sampleRate: 48000,
        numChannels: 1,
      ),
      path: path,
    );
    _path = path;
    _startedAt = DateTime.now();
  }

  Future<VoiceClip?> stop() async {
    if (_startedAt == null) return null;
    final started = _startedAt!;
    _startedAt = null;
    final path = await _recorder.stop() ?? _path;
    _path = null;
    if (path == null) return null;
    final elapsed = DateTime.now().difference(started).inMilliseconds;
    final durationMs = elapsed.clamp(1, maxMillis);
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() <= 0) return null;
    return VoiceClip(path: path, durationMs: durationMs);
  }

  Future<void> cancel() async {
    if (_startedAt == null) return;
    _startedAt = null;
    try {
      final path = await _recorder.stop();
      final file = File(path ?? _path ?? '');
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
    _path = null;
  }

  Future<void> dispose() async {
    try {
      await cancel();
    } catch (_) {}
    await _recorder.dispose();
  }
}

/// 全局只有一个播放器：同一时间只放一条语音，倍速档位也全局共享。
class VoicePlay {
  VoicePlay._();

  static final VoicePlay instance = VoicePlay._();
  static final AudioPlayer _player = AudioPlayer();

  final ValueNotifier<String?> playing = ValueNotifier<String?>(null);

  /// 倍速档位：1× / 1.5× / 3×。
  static const List<double> rates = <double>[1.0, 1.5, 3.0];

  /// 当前倍速，默认原速。
  final ValueNotifier<double> rate = ValueNotifier<double>(1.0);

  static String labelOf(double value) {
    if (value == value.roundToDouble()) return '${value.toInt()}×';
    return '${value.toStringAsFixed(1)}×';
  }

  String get rateLabel => labelOf(rate.value);

  /// 切到下一档；正在播放时立刻生效。
  Future<void> cycleRate() async {
    final index = rates.indexOf(rate.value);
    final next = rates[(index < 0 ? 0 : index + 1) % rates.length];
    await setRate(next);
  }

  Future<void> setRate(double value) async {
    rate.value = rates.contains(value) ? value : 1.0;
    try {
      await _player.setPlaybackRate(rate.value);
    } catch (_) {
      // 某些平台/解码器不支持改速率，就当没改；不影响播放本身。
    }
  }

  Future<void> toggle(String key, String path) async {
    if (playing.value == key) {
      await stop();
      return;
    }
    await stop();
    try {
      await _player.play(DeviceFileSource(path));
      playing.value = key;
      // play 之后设置才稳：部分平台上 play 会重置速率。
      try {
        await _player.setPlaybackRate(rate.value);
      } catch (_) {}
      _player.onPlayerComplete.first.then((_) {
        if (playing.value == key) playing.value = null;
      });
    } catch (error) {
      playing.value = null;
      await stop();
      throw FormatException('放不出来：$error');
    }
  }

  Future<void> stop() async {
    playing.value = null;
    try {
      await _player.stop();
    } catch (_) {}
  }
}
