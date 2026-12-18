import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/media/media_bridge.dart';

/// 附件预览：图片支持缩放查看与保存；视频 / 文件提供「用系统应用打开」和保存。
class MediaViewerScreen extends StatelessWidget {
  const MediaViewerScreen({
    super.key,
    required this.path,
    required this.title,
    required this.mime,
    this.isImage = false,
    this.isVideo = false,
  });

  final String path;
  final String title;
  final String mime;
  final bool isImage;
  final bool isVideo;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    final exists = file.existsSync();

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        foregroundColor: Colors.white,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15),
        ),
        actions: [
          IconButton(
            tooltip: '保存到下载目录',
            icon: const Icon(Icons.download_outlined),
            onPressed: () async {
              final where = await MediaBridge.saveToDownloads(
                path: path,
                fileName: title.isEmpty ? 'file' : title,
                mime: mime,
              );
              if (!context.mounted) return;
              _toast(context, where == null ? '保存失败' : '已保存到$where');
            },
          ),
          IconButton(
            tooltip: '用其他应用打开',
            icon: const Icon(Icons.open_in_new),
            onPressed: () async {
              final ok = await MediaBridge.openFile(path: path, mime: mime);
              if (!context.mounted) return;
              if (!ok) _toast(context, '没有能打开这种文件的应用');
            },
          ),
        ],
      ),
      body: !exists
          ? const Center(
              child: Text('文件不在了', style: TextStyle(color: Colors.white70)),
            )
          : isImage
              ? InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: Center(
                    child: Image.file(
                      file,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Text(
                        '这张图片打不开',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  ),
                )
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isVideo
                              ? Icons.play_circle_outline
                              : Icons.insert_drive_file_outlined,
                          size: 76,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          isVideo ? '视频交给系统播放器打开' : '文件交给能打开它的应用',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 22),
                        FilledButton.icon(
                          onPressed: () async {
                            final ok = await MediaBridge.openFile(
                              path: path,
                              mime: mime,
                            );
                            if (!context.mounted) return;
                            if (!ok) _toast(context, '没有能打开这种文件的应用');
                          },
                          icon: const Icon(Icons.play_arrow),
                          label: Text(isVideo ? '播放' : '打开'),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }

  static void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
  }
}

/// 拷一段文本，顺带提示。
Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  MediaViewerScreen._toast(context, '已复制');
}
