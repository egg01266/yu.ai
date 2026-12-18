import 'dart:convert';
import 'dart:math';

/// 协议常量，取值与 OctChat 服务端 0.26.3 一致。
class OctLimits {
  OctLimits._();

  /// 单帧上限 2 MiB，超过服务端直接断开。
  static const int maxFrameBytes = 2 * 1024 * 1024;

  /// 文件块 1 MiB。
  static const int chunkBytes = 1024 * 1024;

  /// 单文件 64 MiB。
  static const int maxFileBytes = 64 * 1024 * 1024;

  /// 文本 200000 个 Unicode 字符。
  static const int maxTextRunes = 200000;

  /// 心跳 30s，空闲 90s 断开。
  static const Duration pingInterval = Duration(seconds: 30);
  static const Duration idleTimeout = Duration(seconds: 90);
}

/// 帧编解码：一行一个 UTF-8 JSON。
class OctFrames {
  OctFrames._();

  static final Random _random = Random.secure();

  /// 一帧编码为可写字节（含结尾换行），并在本地先做 2 MiB 上限检查。
  static List<int> encode(Map<String, dynamic> frame) {
    final bytes = utf8.encode('${jsonEncode(frame)}\n');
    if (bytes.length > OctLimits.maxFrameBytes) {
      throw OctProtocolException('单帧超过 2 MiB，服务端会断开连接');
    }
    return bytes;
  }

  /// 解析一行；空行与非法 JSON 返回 null。
  static Map<String, dynamic>? decode(String line) {
    final text = line.trim();
    if (text.isEmpty) return null;
    try {
      final value = jsonDecode(text);
      if (value is Map) return value.cast<String, dynamic>();
    } catch (_) {
      // 保留在原位：坏帧直接丢弃，等对端重发。
    }
    return null;
  }

  /// `msg_id`：客户端生成，缺省时服务端也会生成 `f_<16hex>`。
  static String newMsgId() => 'f_${_hex(8)}';

  /// `file_id` 需匹配 `^[A-Za-z0-9_-]{6,80}$`。
  static String newFileId() => 'f_${_hex(8)}';

  static String _hex(int bytes) {
    final buffer = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}

/// 协议层异常：`code` 为服务端鉴权错误码（若有），`message` 是中文说明。
class OctProtocolException implements Exception {
  final String message;
  final String? code;

  /// 服务端要求重新登录（`account_required:true`）。
  final bool accountRequired;

  OctProtocolException(
    this.message, {
    this.code,
    this.accountRequired = false,
  });

  @override
  String toString() => message;
}

/// 文本校验：去首尾空白后非空，且不超过 200000 个字符。
String? validateText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return '空消息不发';
  if (text.runes.length > OctLimits.maxTextRunes) return '消息太长';
  return null;
}

/// 群号规范化：转大写并剔除字母数字以外的字符（服务端同样处理）。
String normalizeGroupId(String raw) {
  final upper = raw.trim().toUpperCase();
  return upper.replaceAll(RegExp('[^A-Z0-9]'), '');
}
