import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_toast.dart';

/// 优先调用系统原生 Toast；在非 Android 平台或通道不可用时回退到应用内浮层。
class SystemToast {
  SystemToast._();

  static const MethodChannel _channel = MethodChannel('yu.ai/channel');

  static Future<void> show(BuildContext context, String message) async {
    try {
      await _channel.invokeMethod<bool>('showToast', {'message': message});
    } catch (_) {
      if (context.mounted) AppToast.show(context, message);
    }
  }
}
