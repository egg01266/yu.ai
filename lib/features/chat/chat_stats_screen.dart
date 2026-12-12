import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ui/app_colors.dart';
import '../../state/session_controller.dart';

/// 会话统计页。想显示哪几项由用户自己勾，勾选存在本机。
class ChatStatsScreen extends StatefulWidget {
  final String sessionId;

  const ChatStatsScreen({super.key, required this.sessionId});

  @override
  State<ChatStatsScreen> createState() => _ChatStatsScreenState();
}

class _ChatStatsScreenState extends State<ChatStatsScreen> {
  static const _prefsKey = 'chat_stats_items';
  static const _allKeys = <String>['total', 'mine', 'theirs', 'chars', 'days'];
  static const _labels = <String, String>{
    'total': '消息总数',
    'mine': '我发的',
    'theirs': '对方发的',
    'chars': '总字数',
    'days': '活跃天数',
  };

  Set<String> _visible = {..._allKeys};
  Map<String, num> _stats = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_prefsKey);
    final stats = await context.read<SessionController>().sessionStats(widget.sessionId);
    if (!mounted) return;
    setState(() {
      if (raw != null) _visible = raw.toSet();
      _stats = stats;
      _loading = false;
    });
  }

  Future<void> _toggle(String key) async {
    setState(() {
      if (_visible.contains(key)) {
        _visible.remove(key);
      } else {
        _visible.add(key);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefsKey, _visible.toList());
  }

  String _fmt(String key) {
    final v = _stats[key] ?? 0;
    if (key == 'chars') return '$v 字';
    if (key == 'days') return '$v 天';
    return '$v 条';
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(title: const Text('聊天统计')),
      body: _loading
          ? const Center(child: CircularProgressIndicator.adaptive())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  decoration: BoxDecoration(
                    color: pal.surfaceAlt,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      for (final key in _allKeys)
                        if (_visible.contains(key))
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _labels[key]!,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: pal.textSecondary,
                                    ),
                                  ),
                                ),
                                Text(
                                  _fmt(key),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: pal.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  '显示项',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: pal.textTertiary,
                  ),
                ),
                const SizedBox(height: 4),
                for (final key in _allKeys)
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _labels[key]!,
                      style: TextStyle(fontSize: 14.5, color: pal.textPrimary),
                    ),
                    value: _visible.contains(key),
                    activeTrackColor: pal.primary,
                    onChanged: (_) => _toggle(key),
                  ),
              ],
            ),
    );
  }
}
