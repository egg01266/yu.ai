import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/app_colors.dart';
import '../../core/ui/system_toast.dart';
import '../../core/ui/tg_theme.dart';
import '../../extensions/extension_controller.dart';
import '../../extensions/runtime/plugin_host.dart';
import 'mcp_screen.dart';
import 'plugin_detail_screen.dart';

/// 扩展页：模块（插件）与 MCP 两个页签。
class ExtensionsScreen extends StatefulWidget {
  const ExtensionsScreen({super.key});

  @override
  State<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends State<ExtensionsScreen> {
  bool _moduleTab = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ext = context.read<ExtensionController>();
      ext.toast = (m) {
        if (!mounted || m.isEmpty) return;
        SystemToast.show(context, m);
      };
      if (ext.plugins.isEmpty) unawaited(ext.load());
    });
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final ext = context.read<ExtensionController>();
      final plugin = await ext.installFile(path);
      if (!mounted) return;
      SystemToast.show(context, '已安装「${plugin.name}」');
    } catch (e) {
      if (!mounted) return;
      SystemToast.show(context, '安装失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ext = context.watch<ExtensionController>();
    final pal = context.pal;
    return Scaffold(
      appBar: AppBar(
        title: const Text('扩展'),
        actions: [
          if (_moduleTab)
            IconButton(
              tooltip: '刷新',
              onPressed: () => ext.load(),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _Segmented(
              moduleTab: _moduleTab,
              onChanged: (v) => setState(() => _moduleTab = v),
            ),
          ),
          Expanded(
            child: _moduleTab ? _buildModules(ext, pal) : const McpScreen(),
          ),
        ],
      ),
      floatingActionButton: _moduleTab
          ? FloatingActionButton(
              onPressed: _busy ? null : _import,
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_rounded, size: 26),
            )
          : null,
    );
  }

  Widget _buildModules(ExtensionController ext, AppPalette pal) {
    if (ext.loading && ext.plugins.isEmpty) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    final children = <Widget>[];

    if (ext.plugins.isEmpty) {
      children.add(const Padding(
        padding: EdgeInsets.fromLTRB(24, 40, 24, 8),
        child: _Empty(
          icon: Icons.extension_outlined,
          title: '还没有装扩展',
          subtitle: '点右下角的加号，导入模块包（.tar.xz）',
        ),
      ));
    } else {
      for (var i = 0; i < ext.plugins.length; i++) {
        final p = ext.plugins[i];
        if (i > 0) {
          children.add(Divider(
            height: 1,
            thickness: 0.5,
            indent: 76,
            color: context.tg.divider,
          ));
        }
        children.add(_PluginRow(
          plugin: p,
          onOpen: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PluginDetailScreen(pluginId: p.id),
            ),
          ),
          onToggle: (v) => ext.setEnabled(p.id, v),
          onUninstall: () => _confirmUninstall(ext, p),
        ));
      }
    }

    children.add(const SizedBox(height: 96));
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 0),
      children: children,
    );
  }

  Future<void> _confirmUninstall(
      ExtensionController ext, InstalledPlugin plugin) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('卸载「${plugin.name}」？'),
        content: const Text('模块文件、它的设置和密钥都会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ext.uninstall(plugin.id);
    if (!mounted) return;
    SystemToast.show(context, '已卸载');
  }
}

class _PluginRow extends StatelessWidget {
  final InstalledPlugin plugin;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUninstall;

  const _PluginRow({
    required this.plugin,
    required this.onOpen,
    required this.onToggle,
    required this.onUninstall,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final name = plugin.name.trim();
    final initial = name.isEmpty ? '扩' : name.substring(0, 1);
    return InkWell(
      onTap: onOpen,
      onLongPress: () => _showMenu(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: plugin.enabled ? pal.primarySoft : pal.surfaceAlt,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                initial,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: plugin.enabled ? pal.primary : pal.textTertiary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          plugin.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: pal.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'v${plugin.version}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: pal.textTertiary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    plugin.runnable
                        ? (plugin.enabled
                            ? '已启用 · ${plugin.granted.length} 项权限'
                            : '已停用')
                        : plugin.unavailableReason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: plugin.runnable
                          ? pal.textTertiary
                          : (plugin.enabled ? pal.danger : pal.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
            Switch.adaptive(
              value: plugin.enabled,
              activeTrackColor: pal.primary,
              onChanged: plugin.runnable ? onToggle : null,
            ),
          ],
        ),
      ),
    );
  }

  void _showMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: const Text('打开设置'),
              onTap: () {
                Navigator.of(context).pop();
                onOpen();
              },
            ),
            ListTile(
              leading: Icon(plugin.enabled
                  ? Icons.pause_circle_outline_rounded
                  : Icons.play_circle_outline_rounded),
              title: Text(plugin.enabled ? '停用' : '启用'),
              onTap: () {
                Navigator.of(context).pop();
                onToggle(!plugin.enabled);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('卸载'),
              onTap: () {
                Navigator.of(context).pop();
                onUninstall();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Segmented extends StatelessWidget {
  final bool moduleTab;
  final ValueChanged<bool> onChanged;
  const _Segmented({required this.moduleTab, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          _SegItem(
            label: '模块',
            selected: moduleTab,
            onTap: () => onChanged(true),
          ),
          _SegItem(
            label: 'MCP',
            selected: !moduleTab,
            onTap: () => onChanged(false),
          ),
        ],
      ),
    );
  }
}

class _SegItem extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _SegItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: TgMotion.normal,
          curve: TgMotion.curve,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? pal.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(
                          alpha: context.isDark ? 0.3 : 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: AnimatedDefaultTextStyle(
            duration: TgMotion.fast,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? pal.textPrimary : pal.textTertiary,
            ),
            child: Text(label),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const _Empty({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: pal.primarySoft,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(icon, size: 34, color: pal.primary),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: pal.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(fontSize: 13, color: pal.textTertiary),
          ),
        ],
      ),
    );
  }
}
