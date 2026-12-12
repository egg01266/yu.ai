import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/update_info.dart';
import '../network/update_service.dart';
import 'system_toast.dart';

/// 更新检查入口与提示弹窗。
class UpdateHelper {
  const UpdateHelper._();

  /// 手动检查：仅当远端版本严格高于当前版本才弹窗；
  /// 相同或更低（含数据无效）用系统 Toast 提示已是最新。
  static Future<void> checkManually(BuildContext context) async {
    try {
      final info = await UpdateService.checkForUpdate();
      if (!context.mounted) return;
      if (info != null) {
        showUpdateDialog(context, info);
      } else {
        await SystemToast.show(context, '当前已是最新版本');
      }
    } catch (_) {
      if (context.mounted) {
        await SystemToast.show(context, '检查更新失败，请稍后重试');
      }
    }
  }

  static void showUpdateDialog(BuildContext context, UpdateInfo info) {
    showDialog(
      context: context,
      barrierDismissible: !info.forceUpdate,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Text('发现新版本 ${info.versionName}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: info.updateLog
                  .map((line) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          line.isEmpty ? ' ' : line,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 1.4,
                            color: Color(0xFF444444),
                          ),
                        ),
                      ))
                  .toList(),
            ),
          ),
        ),
        actions: [
          if (!info.forceUpdate)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('稍后'),
            ),
          FilledButton(
            onPressed: () => _openDownload(ctx, info.apkUrl),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
  }

  static Future<void> _openDownload(BuildContext context, String url) async {
    var target = url.trim();
    if (target.isEmpty) {
      await SystemToast.show(context, '下载地址为空');
      return;
    }
    if (!target.startsWith('http://') && !target.startsWith('https://')) {
      target = 'https://$target';
    }
    final uri = Uri.tryParse(target);
    if (uri == null) {
      await SystemToast.show(context, '下载地址无效');
      return;
    }
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      await SystemToast.show(context, '无法打开下载地址：$target');
    }
  }
}
