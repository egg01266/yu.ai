import 'package:flutter/material.dart';

import '../../core/app_version.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../core/ui/update_dialog.dart';
import '../favorites/favorites_screen.dart';
import '../memory/memory_screen.dart';
import '../settings/settings_screen.dart';

/// 「我的」：资料头 + 分组列表 + 检查更新。
class MineScreen extends StatefulWidget {
  const MineScreen({super.key});

  @override
  State<MineScreen> createState() => _MineScreenState();
}

class _MineScreenState extends State<MineScreen> {
  bool _checking = false;

  Future<void> _checkUpdate() async {
    if (_checking) return;
    setState(() => _checking = true);
    await UpdateHelper.checkManually(context);
    if (mounted) setState(() => _checking = false);
  }

  void _push(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const SizedBox(height: 24),
            Center(
              child: Column(
                children: [
                  TgAvatar(name: 'yu.ai', size: 76, colorSeed: 1),
                  const SizedBox(height: 12),
                  Text(
                    '未命名',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: p.primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '当前版本 ${AppVersion.versionName}',
                    style: TextStyle(fontSize: 13, color: p.secondaryText),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            _Group(
              children: [
                _Entry(
                  icon: Icons.bookmark_border,
                  label: '收藏',
                  onTap: () => _push(const FavoritesScreen()),
                ),
                const _Sep(),
                _Entry(
                  icon: Icons.psychology_outlined,
                  label: '记忆',
                  onTap: () => _push(const MemoryScreen()),
                ),
                const _Sep(),
                _Entry(
                  icon: Icons.tune,
                  label: '设置',
                  onTap: () => _push(const SettingsScreen()),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _Group(
              children: [
                _Entry(
                  icon: Icons.system_update_alt,
                  label: '检查更新',
                  subtitle: '当前 ${AppVersion.versionName}',
                  trailing: _checking
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.accent,
                          ),
                        )
                      : null,
                  onTap: _checkUpdate,
                ),
              ],
            ),
            const SizedBox(height: 26),
            Center(
              child: Text(
                'yu.ai · 本地存储 · 无云端账户',
                style: TextStyle(fontSize: 11.5, color: p.secondaryText),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider, width: 0.5),
      ),
      child: Column(children: children),
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep();

  @override
  Widget build(BuildContext context) =>
      Divider(height: 0.5, thickness: 0.5, color: context.tg.divider, indent: 56);
}

class _Entry extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  const _Entry({
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return InkWell(
      onTap: onTap,
      highlightColor: p.pressedRow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 18, color: p.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 15.5,
                      color: p.primaryText,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle!,
                        style: TextStyle(fontSize: 11.5, color: p.secondaryText),
                      ),
                    ),
                ],
              ),
            ),
            trailing ??
                Icon(Icons.chevron_right, size: 20, color: p.secondaryText),
          ],
        ),
      ),
    );
  }
}
