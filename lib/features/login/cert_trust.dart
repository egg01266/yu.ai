import 'package:flutter/material.dart';

import '../../core/ui/crash_guard.dart';
import '../../core/ui/tg_theme.dart';

/// 服务端证书首次信任确认（自签或未知 CA 时弹出）。
Future<bool> askCertificateTrust(String fingerprint) async {
  final context = CrashGuard.navigatorKey.currentContext;
  if (context == null) return false;
  final p = context.tg;
  final trusted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: p.surface,
      title: Text(
        '信任此服务器证书？',
        style: TextStyle(color: p.primaryText),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '这是第一次连接该服务器。确认指纹与本机服务端启动日志一致后再信任，'
            '信任后会固定该指纹，证书变化会再次拦截。',
            style: TextStyle(color: p.secondaryText, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 12),
          SelectableText(
            fingerprint,
            style: TextStyle(
              color: p.primaryText,
              fontSize: 12,
              fontFamily: 'monospace',
              height: 1.6,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text('取消', style: TextStyle(color: p.secondaryText)),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text('信任', style: TextStyle(color: p.accent)),
        ),
      ],
    ),
  );
  return trusted == true;
}
