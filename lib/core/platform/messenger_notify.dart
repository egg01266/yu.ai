import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 新消息本地通知。
///
/// 逻辑全在原生侧：一个会话一个通知 id，后到的消息顶替前一条并累积条数，
/// 点通知带着 conv_id 回到 App，这里再通过 [openedConversation] 交给界面层。
class MessengerNotify {
  MessengerNotify._();

  static const _channel = MethodChannel('yu.ai/channel');
  static final StreamController<String> _opens =
      StreamController<String>.broadcast();
  static bool _hooked = false;

  /// 用户从通知栏点进来的会话 id。
  static Stream<String> get openedConversation => _opens.stream;

  /// 冷启动时从通知进来的会话（只取一次）。
  static Future<String> takePending() async {
    if (!Platform.isAndroid) return '';
    try {
      final id = await _channel.invokeMethod<String>('takePendingConversation');
      return id ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 注册原生回调。必须在 runApp 前后尽早调用一次。
  static void hook() {
    if (_hooked || !Platform.isAndroid) return;
    _hooked = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openConversation') {
        final args = call.arguments;
        final id = args is Map ? (args['conv_id'] as String?) : null;
        if (id != null && id.isNotEmpty) _opens.add(id);
      }
      return null;
    });
  }

  /// Android 13+ 要运行时申请通知权限；已经授权直接返回 true。
  static Future<bool> ensurePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _channel.invokeMethod<bool>('notificationPermission');
      return ok ?? true;
    } catch (e) {
      debugPrint('[notify] 申请通知权限失败：$e');
      return false;
    }
  }

  static Future<void> showMessage({
    required String conversationId,
    required String title,
    required String body,
  }) async {
    if (!Platform.isAndroid || conversationId.isEmpty) return;
    try {
      await _channel.invokeMethod('messageNotify', {
        'conv_id': conversationId,
        'title': title,
        'body': body,
      });
    } catch (e) {
      debugPrint('[notify] 发通知失败：$e');
    }
  }

  static Future<void> clearConversation(String conversationId) async {
    if (!Platform.isAndroid || conversationId.isEmpty) return;
    try {
      await _channel.invokeMethod(
        'clearConversationNotify',
        {'conv_id': conversationId},
      );
    } catch (_) {}
  }

  /// 退出登录时清掉所有新消息通知。
  static Future<void> clearAll() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('clearAllNotify');
    } catch (_) {}
  }
}
