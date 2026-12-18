import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_version.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../core/ui/update_dialog.dart';
import '../../state/chat_store.dart';
import '../../state/settings_controller.dart';

/// 我的：本机昵称、主题、更新与版本信息。
class MineScreen extends StatelessWidget {
  const MineScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final settings = context.watch<SettingsController>();
    final store = context.watch<ChatStore>();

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
          InkWell(
            onTap: () => _editNickname(context, settings),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Row(
                children: [
                  TgAvatar(
                    name: settings.nickname,
                    size: 64,
                    colorSeed: settings.avatarSeed,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          settings.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.primaryText,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${store.contacts.length} 位联系人 · '
                          '${store.conversations.length} 个会话',
                          style: TextStyle(
                            color: p.secondaryText,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: p.secondaryText),
                ],
              ),
            ),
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
                title: '版本',
                value: '${AppVersion.versionName} (${AppVersion.versionCode})',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _editNickname(
    BuildContext context,
    SettingsController settings,
  ) async {
    final controller = TextEditingController(text: settings.nickname);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final p = dialogContext.tg;
        return AlertDialog(
          backgroundColor: p.surface,
          title: Text('修改昵称', style: TextStyle(color: p.primaryText)),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 20,
            style: TextStyle(color: p.primaryText),
            decoration: const InputDecoration(hintText: '输入昵称'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('取消', style: TextStyle(color: p.secondaryText)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('保存', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
    final name = controller.text.trim();
    controller.dispose();
    if (ok == true) await settings.setNickname(name);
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
  const _Row({required this.title, this.value, this.onTap});

  final String title;
  final String? value;
  final VoidCallback? onTap;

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
                style: TextStyle(color: p.primaryText, fontSize: 15),
              ),
            ),
            if (value != null)
              Text(
                value!,
                style: TextStyle(color: p.secondaryText, fontSize: 14),
              ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: p.secondaryText),
            ],
          ],
        ),
      ),
    );
  }
}
