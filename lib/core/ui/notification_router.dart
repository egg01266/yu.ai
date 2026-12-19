import 'package:flutter/material.dart';

import '../../features/chat/chat_screen.dart';
import '../../state/im_client.dart';
import '../platform/messenger_notify.dart';
import 'crash_guard.dart';

/// 把「点了通知要看哪个会话」接到页面栈上。
///
/// 冷启动、热启动、以及 App 还在后台时点的通知都走这里；
/// 还没登录或页面栈没建好时先记下，等下一次有机会再打开。
class NotificationRouter {
  NotificationRouter._();

  static ImClient? _im;
  static String? _pending;

  static void install(ImClient im) {
    _im = im;
    MessengerNotify.hook();
    MessengerNotify.openedConversation.listen(open);
    MessengerNotify.takePending().then((id) {
      if (id.isNotEmpty) open(id);
    });
  }

  static void open(String conversationId) {
    if (conversationId.isEmpty) return;
    final im = _im;
    if (im == null || !im.hasSession) return;
    _pending = conversationId;
    _drain(0);
  }

  static void _drain(int attempt) {
    final id = _pending;
    if (id == null) return;
    final navigator = CrashGuard.navigatorKey.currentState;
    if (navigator == null) {
      if (attempt < 10) {
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          _drain(attempt + 1);
        });
      }
      return;
    }
    _pending = null;
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(conversationId: id),
      ),
    );
  }
}
