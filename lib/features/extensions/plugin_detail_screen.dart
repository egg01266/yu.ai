import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/app_colors.dart';
import '../../core/ui/system_toast.dart';
import '../../extensions/extension_controller.dart';
import '../../extensions/runtime/jsvm.dart';
import '../../extensions/runtime/permissions.dart';
import '../../extensions/runtime/plugin_host.dart';
import '../../extensions/runtime/plugin_settings.dart';

/// 单个扩展的详情页：设置项、权限、运行日志。
class PluginDetailScreen extends StatefulWidget {
  final String pluginId;

  const PluginDetailScreen({super.key, required this.pluginId});

  @override
  State<PluginDetailScreen> createState() => _PluginDetailScreenState();
}

class _PluginDetailScreenState extends State<PluginDetailScreen> {
  PluginManifest _manifest = const PluginManifest();
  Map<String, dynamic> _values = {};
  List<String> _declared = [];
  final List<JsLog> _logs = [];
  StreamSubscription<JsLog>? _logSub;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  @override
  void dispose() {
    _logSub?.cancel();
    super.dispose();
  }

  InstalledPlugin? get _plugin {
    final ext = context.read<ExtensionController>();
    for (final p in ext.plugins) {
      if (p.id == widget.pluginId) return p;
    }
    return null;
  }

  Future<void> _boot() async {
    final ext = context.read<ExtensionController>();
    final plugin = _plugin;
    if (plugin == null) return;
    _logSub ??= ext.logs.listen((log) {
      if (!mounted) return;
      setState(() {
        _logs.add(log);
        if (_logs.length > 300) _logs.removeAt(0);
      });
    });
    final manifest = await PluginManifest.load(plugin);
    final values = await PluginKv.readAllRaw(plugin.id);
    final declared = await ext.declaredPermissions(plugin);
    if (!mounted) return;
    setState(() {
      _manifest = manifest;
      _values = values;
      _declared = declared;
    });
  }

  Future<void> _run({String? action}) async {
    final plugin = _plugin;
    if (plugin == null) return;
    setState(() => _running = true);
    try {
      await context.read<ExtensionController>().run(plugin, action: action);
    } catch (e) {
      if (mounted) SystemToast.show(context, '运行失败：$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ext = context.watch<ExtensionController>();
    InstalledPlugin? plugin;
    for (final p in ext.plugins) {
      if (p.id == widget.pluginId) plugin = p;
    }
    final pal = context.pal;
    if (plugin == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('扩展')),
        body: const Center(child: Text('这个扩展已经被卸载了')),
      );
    }
    final p = plugin;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(p.name),
          bottom: const TabBar(
            tabs: [
              Tab(text: '设置'),
              Tab(text: '权限'),
              Tab(text: '日志'),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '运行一次',
              onPressed: _running || !p.enabled ? null : () => _run(),
              icon: _running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_rounded),
            ),
          ],
        ),
        body: TabBarView(
          children: [
            _buildSettings(p, pal),
            _buildPermissions(p, pal),
            _buildLogs(pal),
          ],
        ),
      ),
    );
  }

  Widget _buildSettings(InstalledPlugin p, AppPalette pal) {
    final fields = _manifest.fields;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _Card(
          children: [
            _infoRow('版本', p.version),
            _infoRow('引擎', p.engine),
            _infoRow('目录', p.dir, small: true),
            _infoRow('已授权', '${p.granted.length} 项'),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                '启用',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: pal.textPrimary,
                ),
              ),
            ),
            Switch.adaptive(
              value: p.enabled,
              activeTrackColor: pal.primary,
              onChanged: p.runnable
                  ? (v) => context.read<ExtensionController>().setEnabled(p.id, v)
                  : null,
            ),
          ],
        ),
        if (!p.runnable)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              p.unavailableReason,
              style: TextStyle(fontSize: 12.5, color: pal.danger),
            ),
          ),
        const SizedBox(height: 20),
        if (fields.isEmpty && _manifest.actions.isEmpty)
          Text(
            '这个扩展没有声明设置项。',
            style: TextStyle(fontSize: 13.5, color: pal.textTertiary),
          ),
        for (final f in fields) _buildField(p, f, pal),
        if (_manifest.actions.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            '操作',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: pal.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          for (final a in _manifest.actions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _running ? null : () => _run(action: a.id),
                  child: Text(a.label),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _infoRow(String label, String value, {bool small = false}) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: pal.textTertiary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: small ? 11.5 : 13.5,
                color: pal.textSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(InstalledPlugin p, PluginField f, AppPalette pal) {
    final value = _values[f.key] ?? f.defaultValue;
    if (f.type == 'switch') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f.label,
                    style: TextStyle(fontSize: 14.5, color: pal.textPrimary),
                  ),
                  if (f.hint.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        f.hint,
                        style: TextStyle(fontSize: 11.5, color: pal.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
            Switch.adaptive(
              value: value == true,
              activeTrackColor: pal.primary,
              onChanged: (v) async {
                await PluginKv.write(p.id, f, v);
                setState(() => _values[f.key] = v);
              },
            ),
          ],
        ),
      );
    }
    final shown = f.isSecret && value != null && '$value'.isNotEmpty
        ? '••••••••'
        : (value == null ? '未设置' : '$value');
    return InkWell(
      onTap: () => _editField(p, f, value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f.label,
                    style: TextStyle(fontSize: 14.5, color: pal.textPrimary),
                  ),
                  if (f.hint.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        f.hint,
                        style: TextStyle(fontSize: 11.5, color: pal.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                shown,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 13.5, color: pal.textTertiary),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: pal.textTertiary),
          ],
        ),
      ),
    );
  }

  Future<void> _editField(InstalledPlugin p, PluginField f, dynamic current) async {
    if (f.type == 'select' && f.options.isNotEmpty) {
      final picked = await showModalBottomSheet<PluginOption>(
        context: context,
        showDragHandle: true,
        builder: (_) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final o in f.options)
                ListTile(
                  title: Text(o.label),
                  trailing: '${current ?? ''}' == o.value
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.of(context).pop(o),
                ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      await PluginKv.write(p.id, f, picked.value);
      setState(() => _values[f.key] = picked.value);
      return;
    }
    final ctrl = TextEditingController(
      text: f.isSecret ? '' : (current == null ? '' : '$current'),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(f.label),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: f.isSecret,
          keyboardType: f.type == 'number' ? TextInputType.number : null,
          decoration: InputDecoration(hintText: f.hint.isEmpty ? null : f.hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final text = ctrl.text.trim();
    final value = f.type == 'number' ? (num.tryParse(text) ?? 0) : text;
    await PluginKv.write(p.id, f, value);
    if (!mounted) return;
    setState(() => _values[f.key] = value);
  }

  Widget _buildPermissions(InstalledPlugin p, AppPalette pal) {
    if (_declared.isEmpty) {
      return Center(
        child: Text(
          '这个扩展没有申请任何权限。',
          style: TextStyle(fontSize: 13.5, color: pal.textTertiary),
        ),
      );
    }
    // 声明了但还没逐项授权的也算进来，用户才能逐条开关。
    final all = normalizePermissions([..._declared, ...p.granted]);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Text(
          '扩展只能使用这里打开的能力。关掉一项，对应接口会直接返回「无权限」。',
          style: TextStyle(fontSize: 12.5, color: pal.textTertiary, height: 1.5),
        ),
        const SizedBox(height: 12),
        for (final id in all) _permissionTile(p, id, pal),
      ],
    );
  }

  Widget _permissionTile(InstalledPlugin p, String id, AppPalette pal) {
    final info = describePermission(id);
    final granted = permissionAllows(p.granted, id);
    final riskColor = switch (info.risk) {
      PermissionRisk.high => pal.danger,
      PermissionRisk.medium => const Color(0xFFCC8A00),
      PermissionRisk.low => pal.textTertiary,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        info.label,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: pal.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: riskColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        switch (info.risk) {
                          PermissionRisk.high => '高风险',
                          PermissionRisk.medium => '中风险',
                          PermissionRisk.low => '低风险',
                        },
                        style: TextStyle(fontSize: 10, color: riskColor),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  info.detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: pal.textTertiary,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch.adaptive(
            value: granted,
            activeTrackColor: pal.primary,
            onChanged: (v) =>
                context.read<ExtensionController>().grant(p.id, id, v),
          ),
        ],
      ),
    );
  }

  Widget _buildLogs(AppPalette pal) {
    if (_logs.isEmpty) {
      return Center(
        child: Text(
          '还没有日志。运行一次扩展就会出现在这里。',
          style: TextStyle(fontSize: 13.5, color: pal.textTertiary),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      itemCount: _logs.length,
      itemBuilder: (_, i) {
        final log = _logs[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '[${log.stream}] ${log.text}',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 11.5,
              color: pal.textSecondary,
              height: 1.4,
            ),
          ),
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  final List<Widget> children;
  const _Card({required this.children});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: pal.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(children: children),
    );
  }
}
