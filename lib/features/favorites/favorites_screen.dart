import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/tg_theme.dart';
import '../../models/favorite_item.dart';
import '../../models/message.dart';
import '../../state/favorites_store.dart';
import '../chat/media_viewer.dart';

/// 收藏列表：只看本机存下的内容。
class FavoritesScreen extends StatelessWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final favorites = context.watch<FavoritesStore>();

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '收藏',
          style: TextStyle(
            color: p.primaryText,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          if (favorites.items.isNotEmpty)
            TextButton(
              onPressed: () => _confirmClear(context, favorites),
              child: Text('清空', style: TextStyle(color: p.danger)),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: favorites.items.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.star_border, size: 64, color: p.secondaryText),
                  const SizedBox(height: 12),
                  Text(
                    '还没有收藏',
                    style: TextStyle(color: p.primaryText, fontSize: 15),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '在聊天里多选消息后点「收藏」',
                    style: TextStyle(color: p.secondaryText, fontSize: 13),
                  ),
                ],
              ),
            )
          : ListView.separated(
              itemCount: favorites.items.length,
              separatorBuilder: (_, _) => Padding(
                padding: const EdgeInsets.only(left: 68),
                child: Container(height: 0.5, color: p.divider),
              ),
              itemBuilder: (context, i) {
                final item = favorites.items[i];
                return ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      switch (item.kind) {
                        MessageKind.text => Icons.chat_bubble_outline,
                        MessageKind.image => Icons.image_outlined,
                        MessageKind.video => Icons.play_circle_outline,
                        MessageKind.file => Icons.insert_drive_file_outlined,
                        MessageKind.audio => Icons.mic_none,
                      },
                      size: 20,
                      color: p.accent,
                    ),
                  ),
                  title: Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.primaryText, fontSize: 14.5),
                  ),
                  subtitle: Text(
                    '${item.conversationTitle} · ${item.sender} · ${_timeLabel(item)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.secondaryText, fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: Icon(Icons.delete_outline, size: 20, color: p.secondaryText),
                    onPressed: () => favorites.remove(item.id),
                  ),
                  onTap: () => _open(context, item),
                );
              },
            ),
    );
  }

  static String _timeLabel(FavoriteItem item) {
    final t = item.time;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  void _open(BuildContext context, FavoriteItem item) {
    if (item.kind == MessageKind.text) {
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          content: SingleChildScrollView(child: Text(item.text)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                copyText(context, item.text);
              },
              child: const Text('复制'),
            ),
          ],
        ),
      );
      return;
    }

    final path = item.localPath;
    if (path == null || !File(path).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原文件不在本机了，回原会话里再下载一次')),
      );
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MediaViewerScreen(
        path: path,
        title: item.fileName ?? item.summary,
        mime: item.mime ?? 'application/octet-stream',
        isImage: item.kind == MessageKind.image,
        isVideo: item.kind == MessageKind.video,
      ),
    ));
  }

  Future<void> _confirmClear(
    BuildContext context,
    FavoritesStore favorites,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空收藏'),
        content: const Text('收藏的内容只存在本机，清空后不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) await favorites.clear();
  }
}
