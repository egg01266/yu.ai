import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/tools/mcp_client.dart';
import '../../core/ui/app_colors.dart';
import '../../core/ui/system_toast.dart';
import '../../core/ui/tg_theme.dart';

/// MCP 服务器管理页。
class McpScreen extends StatefulWidget {
  const McpScreen({super.key});

  @override
  State<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends State<McpScreen> {
  static const _prefsKey = 'mcp_servers';

  List<McpServer> _servers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    final list = <McpServer>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = jsonDecode(raw);
        if (data is List) {
          for (final item in data) {
            if (item is Map) {
              list.add(McpServer.fromJson(item.cast<String, dynamic>()));
            }
          }
        }
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _servers = list;
      _loading = false;
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode([for (final s in _servers) s.toJson()]),
    );
  }

  Future<void> _add() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: 'http://');
    final tokenCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('添加 MCP 服务器'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: '名称'),
              ),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(labelText: '地址'),
              ),
              TextField(
                controller: tokenCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: '令牌（可选）'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final url = urlCtrl.text.trim();
    if (url.isEmpty || url == 'http://') return;
    setState(() {
      _servers = [
        ..._servers,
        McpServer(
          name: nameCtrl.text.trim().isEmpty ? url : nameCtrl.text.trim(),
          url: url,
          token: tokenCtrl.text.trim(),
        ),
      ];
    });
    await _save();
  }

  Future<void> _open(McpServer server) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => McpToolsScreen(server: server)),
    );
  }

  Future<void> _test(McpServer server) async {
    final client = McpClient(server);
    try {
      await client.initialize();
      final tools = await client.listTools();
      if (!mounted) return;
      SystemToast.show(context, '连接成功，${tools.length} 个工具');
    } catch (e) {
      if (!mounted) return;
      SystemToast.show(context, '连接失败：$e');
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    if (_loading) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    return Stack(
      children: [
        if (_servers.isEmpty)
          Center(
            child: Text(
              '还没有 MCP 服务器。\n模型可以通过它们的工具查资料、做事。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.6,
                color: pal.textTertiary,
              ),
            ),
          )
        else
          ListView.separated(
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: _servers.length,
            separatorBuilder: (_, __) => Divider(
              height: 1,
              thickness: 0.5,
              indent: 16,
              color: context.tg.divider,
            ),
            itemBuilder: (_, i) {
              final s = _servers[i];
              return ListTile(
                title: Text(s.name),
                subtitle: Text(
                  s.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: pal.textTertiary),
                ),
                onTap: () => _open(s),
                onLongPress: () => _showMenu(s),
                trailing: IconButton(
                  tooltip: '测试连接',
                  icon: const Icon(Icons.wifi_tethering_rounded, size: 20),
                  onPressed: () => _test(s),
                ),
              );
            },
          ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(
            onPressed: _add,
            child: const Icon(Icons.add_rounded),
          ),
        ),
      ],
    );
  }

  void _showMenu(McpServer server) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.build_circle_outlined),
              title: const Text('查看工具'),
              onTap: () {
                Navigator.of(context).pop();
                _open(server);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('删除'),
              onTap: () async {
                Navigator.of(context).pop();
                setState(() => _servers = _servers.where((e) => e != server).toList());
                await _save();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 单台 MCP 服务器的工具列表与调用。
class McpToolsScreen extends StatefulWidget {
  final McpServer server;
  const McpToolsScreen({super.key, required this.server});

  @override
  State<McpToolsScreen> createState() => _McpToolsScreenState();
}

class _McpToolsScreenState extends State<McpToolsScreen> {
  late final McpClient _client = McpClient(widget.server);
  List<Map<String, dynamic>> _tools = [];
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      await _client.initialize();
      final tools = await _client.listTools();
      if (!mounted) return;
      setState(() {
        _tools = tools;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _call(Map<String, dynamic> tool) async {
    final name = (tool['name'] ?? '').toString();
    final ctrl = TextEditingController(text: '{}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(name),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: const InputDecoration(labelText: '参数（JSON）'),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('调用'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final args = (jsonDecode(ctrl.text.trim().isEmpty ? '{}' : ctrl.text) as Map)
          .cast<String, dynamic>();
      final result = await _client.callTool(name, args);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('结果'),
          content: SingleChildScrollView(
            child: SelectableText(
              result,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('好'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      SystemToast.show(context, '调用失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Scaffold(
      appBar: AppBar(title: Text(widget.server.name)),
      body: _loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '连接失败：\n$_error',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: pal.danger, fontSize: 13),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: _tools.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 16,
                    color: context.tg.divider,
                  ),
                  itemBuilder: (_, i) {
                    final t = _tools[i];
                    return ListTile(
                      title: Text((t['name'] ?? '').toString()),
                      subtitle: Text(
                        (t['description'] ?? '').toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: pal.textTertiary),
                      ),
                      onTap: () => _call(t),
                      trailing: const Icon(Icons.play_arrow_rounded, size: 20),
                    );
                  },
                ),
    );
  }
}
