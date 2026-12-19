import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';

import '../../core/app_version.dart';
import '../../core/ui/app_toast.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../core/ui/update_dialog.dart';
import '../../state/chat_store.dart';
import '../../state/favorites_store.dart';
import '../../core/media/avatar_image.dart';
import '../../core/net/oct_client.dart';
import '../../state/im_client.dart';
import '../../state/settings_controller.dart';
import '../favorites/favorites_screen.dart';

/// 我的：账号、服务器、主题、更新。
class MineScreen extends StatelessWidget {
  const MineScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final settings = context.watch<SettingsController>();
    final store = context.watch<ChatStore>();
    final im = context.watch<ImClient>();
    final favorites = context.watch<FavoritesStore>();

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
        title: Text(
          '我的',
          style: TextStyle(
            color: p.primaryText,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => _pickAvatar(context, im),
                  child: Stack(
                    children: [
                      TgAvatar(
                        name: im.selfName.isEmpty ? '我' : im.selfName,
                        size: 64,
                        colorSeed: settings.avatarSeed,
                        uid: im.selfUid,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: p.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.surface, width: 2),
                          ),
                          child: const Icon(Icons.photo_camera_rounded,
                              size: 12, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        im.selfName.isEmpty ? '未登录' : im.selfName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.primaryText,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        im.selfUid.isEmpty ? '—' : im.selfUid,
                        style: TextStyle(
                          color: p.secondaryText,
                          fontSize: 13,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        im.isGuest ? '游客账号 · 单设备' : '账号 · 多端同步',
                        style: TextStyle(color: p.secondaryText, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _Group(
            children: [
              _Row(
                title: '昵称',
                value: im.selfName.isEmpty ? '未设置' : im.selfName,
                onTap: () => _editName(context, im),
              ),
              _Row(
                title: '服务器',
                value: '${im.account.host}:${im.account.port}',
              ),
              _Row(
                title: '连接状态',
                value: switch (im.status) {
                  ImStatus.online => '已连接',
                  ImStatus.connecting => '连接中',
                  ImStatus.authenticating => '鉴权中',
                  ImStatus.offline => '未连接',
                },
              ),
              _Row(
                title: '证书指纹',
                value: '查看',
                onTap: () => _showFingerprint(context, im),
              ),
            ],
          ),
          _Group(
            children: [
              _Row(
                title: '收藏',
                value: '${favorites.items.length} 条',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const FavoritesScreen()),
                ),
              ),
              _Row(
                title: '聊天背景图',
                value: settings.hasChatWallpaper ? '已设置' : '默认',
                onTap: () => _pickWallpaper(context, settings),
              ),
            ],
          ),
          _Group(
            children: [
              _Row(
                title: '主题',
                value: switch (settings.themeMode) {
                  ThemeMode.system => '跟随系统',
                  ThemeMode.light => '浅色',
                  ThemeMode.dark => '深色',
                },
                onTap: () => _pickTheme(context, settings),
              ),
              _Row(
                title: '检查更新',
                onTap: () => UpdateHelper.checkManually(context),
              ),
            ],
          ),
          _Group(
            children: [
              _Row(
                title: '会话与联系人',
                value:
                    '${store.contacts.length} 联系人 · ${store.conversations.length} 会话',
              ),
              _Row(
                title: '版本',
                value: '${AppVersion.versionName} (${AppVersion.versionCode})',
              ),
            ],
          ),
          _Group(
            children: [
              _Row(
                title: '退出登录',
                danger: true,
                onTap: () => _logout(context, im),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showFingerprint(BuildContext context, ImClient im) async {
    final p = context.tg;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('服务器证书指纹', style: TextStyle(color: p.primaryText)),
        content: SelectableText(
          im.certificate ?? '尚未建立过 TLS 连接',
          style: TextStyle(
            color: p.secondaryText,
            fontSize: 12,
            fontFamily: 'monospace',
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('关闭', style: TextStyle(color: p.accent)),
          ),
        ],
      ),
    );
  }

  /// 改昵称：默认叫 OctChat，随时可改，改完服务端会同步给其他在线端。
  Future<void> _editName(BuildContext context, ImClient im) async {
    final controller = TextEditingController(text: im.selfName);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.tg.surface,
        title: Text('修改昵称',
            style: TextStyle(color: dialogContext.tg.primaryText)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          style: TextStyle(color: dialogContext.tg.primaryText),
          decoration: const InputDecoration(hintText: '1–24 个字'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('取消',
                style: TextStyle(color: dialogContext.tg.secondaryText)),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text('保存',
                style: TextStyle(color: dialogContext.tg.accent)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    try {
      await im.setName(name);
    } on OctProtocolException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('改名失败：$e')));
    }
  }

  Future<void> _logout(BuildContext context, ImClient im) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.tg.surface,
        title: Text('退出登录', style: TextStyle(color: dialogContext.tg.primaryText)),
        content: const Text('本地聊天记录会保留，下次登录后可继续同步。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消',
                style: TextStyle(color: dialogContext.tg.secondaryText)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('退出', style: TextStyle(color: dialogContext.tg.danger)),
          ),
        ],
      ),
    );
    if (confirmed == true) await im.logout();
  }

  /// 换头像：选图 → 本地压成 128px PNG → 传服务端，谁都能看到。
  Future<void> _pickAvatar(BuildContext context, ImClient im) async {
    if (im.selfUid.isEmpty) {
      AppToast.show(context, '先登录账号才能设置头像');
      return;
    }
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: true,
    );
    final file = picked?.files.single;
    if (file == null) return;
    final raw = file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (raw == null || raw.isEmpty) return;
    if (!context.mounted) return;
    AppToast.show(context, '正在上传头像…');
    try {
      final png = await squareAvatarPng(raw);
      await im.setAvatar(png);
      if (!context.mounted) return;
      AppToast.show(context, '头像已更新');
    } on OctProtocolException catch (e) {
      if (!context.mounted) return;
      AppToast.show(context, e.message);
    } catch (e) {
      if (!context.mounted) return;
      AppToast.show(context, '头像没传上去：$e');
    }
  }

  Future<void> _pickWallpaper(
    BuildContext context,
    SettingsController settings,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.tg.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.image_outlined, color: sheetContext.tg.accent),
              title: Text(
                '从相册选择',
                style: TextStyle(color: sheetContext.tg.primaryText),
              ),
              onTap: () => Navigator.of(sheetContext).pop('pick'),
            ),
            if (settings.hasChatWallpaper)
              ListTile(
                leading:
                    Icon(Icons.restart_alt, color: sheetContext.tg.danger),
                title: Text(
                  '恢复默认背景',
                  style: TextStyle(color: sheetContext.tg.danger),
                ),
                onTap: () => Navigator.of(sheetContext).pop('clear'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;

    if (action == 'clear') {
      await settings.clearChatWallpaper();
      return;
    }

    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: false,
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;
    await settings.setChatWallpaper(path);
  }

  Future<void> _pickTheme(
    BuildContext context,
    SettingsController settings,
  ) async {
    final picked = await showModalBottomSheet<ThemeMode>(
      context: context,
      backgroundColor: context.tg.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            for (final mode in ThemeMode.values)
              ListTile(
                title: Text(
                  switch (mode) {
                    ThemeMode.system => '跟随系统',
                    ThemeMode.light => '浅色',
                    ThemeMode.dark => '深色',
                  },
                  style: TextStyle(
                    color: mode == settings.themeMode
                        ? sheetContext.tg.accent
                        : sheetContext.tg.primaryText,
                  ),
                ),
                trailing: mode == settings.themeMode
                    ? Icon(Icons.check, color: sheetContext.tg.accent, size: 20)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(mode),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) await settings.setThemeMode(picked);
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider, width: 0.5),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Container(height: 0.5, color: p.divider),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.value,
    this.onTap,
    this.danger = false,
  });

  final String title;
  final String? value;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: danger ? p.danger : p.primaryText,
                  fontSize: 15,
                ),
              ),
            ),
            if (value != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Text(
                  value!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(color: p.secondaryText, fontSize: 14),
                ),
              ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: danger ? p.danger : p.secondaryText,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
