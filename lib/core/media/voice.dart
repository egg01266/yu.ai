import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// 一段刚录好的语音。
class VoiceClip {
  final String path;

  /// 四舍五入到秒；下限 1 秒，避免 0 秒气泡。
  final int seconds;

  const VoiceClip({required this.path, required this.seconds});

  int get bytes {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return 0;
    }
  }
}

/// OGG(Opus) 录音：48 kHz 单声道 64 kbps，中等音质。
class VoiceRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  String? _path;
  DateTime? _startedAt;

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
    final seconds =
        (DateTime.now().difference(started).inMilliseconds / 1000).round();
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() <= 0) return null;
    return VoiceClip(path: path, seconds: seconds < 1 ? 1 : seconds);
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

/// 全局只有一个播放器：同一时间只放一条语音。
class VoicePlay {
  VoicePlay._();

  static final VoicePlay instance = VoicePlay._();
  static final AudioPlayer _player = AudioPlayer();

  final ValueNotifier<String?> playing = ValueNotifier<String?>(null);

  Future<void> toggle(String key, String path) async {
    if (playing.value == key) {
      await stop();
      return;
    }
    await stop();
    try {
      await _player.play(DeviceFileSource(path));
      playing.value = key;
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
