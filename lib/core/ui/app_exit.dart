import 'package:flutter/services.dart';

/// 应用退到桌面。
///
/// 回复还没写完时按返回键走这里：把界面收起来，但进程、页面和正在跑的
/// 请求都留着，等回复写完存进会话再让用户自己决定要不要退出。
class AppExit {
  AppExit._();

  static const MethodChannel _channel = MethodChannel('yu.ai/channel');

  /// 返回 true 表示成功退到后台；通道不可用时返回 false。
  static Future<bool> moveToBack() async {
    try {
      final ok = await _channel.invokeMethod<bool>('moveToBack');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}