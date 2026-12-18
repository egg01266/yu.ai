import 'package:flutter/services.dart';

/// 和 Android 原生打交道：把附件存进系统「下载」目录、用系统应用打开本地文件。
///
/// 其他平台（桌面 / iOS）没有注册这个通道，调用会失败，调用方自行降级提示。
class MediaBridge {
  MediaBridge._();

  static const MethodChannel _channel = MethodChannel('yu.ai/channel');

  /// 存到系统下载目录，返回可读的位置描述；失败返回 null。
  static Future<String?> saveToDownloads({
    required String path,
    required String fileName,
    required String mime,
  }) async {
    try {
      return await _channel.invokeMethod<String>('saveToDownloads', {
        'path': path,
        'fileName': fileName,
        'mime': mime.isEmpty ? 'application/octet-stream' : mime,
      });
    } catch (_) {
      return null;
    }
  }

  /// 用系统里能打开这类文件的应用打开它。
  static Future<bool> openFile({
    required String path,
    required String mime,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openFile', {
        'path': path,
        'mime': mime,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
