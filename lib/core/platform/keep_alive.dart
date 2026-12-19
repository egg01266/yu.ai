import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 通知栏常驻：Android 上起一个前台服务保持进程与 socket 活着。
/// 其他平台空实现。
class AppKeepAlive {
  AppKeepAlive._();

  static const _channel = MethodChannel('yu.ai/channel');
  static bool _running = false;

  static Future<void> start() async {
    if (!Platform.isAndroid || _running) return;
    _running = true;
    try {
      await _channel.invokeMethod('keepAliveStart');
    } catch (e) {
      _running = false;
      debugPrint('[keepalive] 启动常驻通知失败：$e');
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid || !_running) return;
    _running = false;
    try {
      await _channel.invokeMethod('keepAliveStop');
    } catch (e) {
      debugPrint('[keepalive] 关闭常驻通知失败：$e');
    }
  }

  /// 常驻通知的副标题跟着连接状态走；没在跑就只在原生侧记一下。
  static String _lastStatus = '';

  static Future<void> setStatus(String text) async {
    if (!Platform.isAndroid || text == _lastStatus) return;
    _lastStatus = text;
    try {
      await _channel.invokeMethod('keepAliveStatus', {'text': text});
    } catch (_) {}
  }
}
