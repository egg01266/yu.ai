import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/chat_session.dart';
import '../../state/session_controller.dart';
import '../chat/chat_screen.dart';

/// 会话列表（文件夹标签 + 76dp 行高 + 右下新建）。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _searching = false;
  String _query = '';
  final TextEditingController _searchCtrl = TextEditingController();

  static const _tabs = ['全部', '重要'];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<ChatSession> _visible(SessionController c) {
    var list = _tab == 1
        ? c.sessions.where((s) => s.pinned).toList()
        : List<ChatSession>.from(c.sessions);
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((s) =>
              s.title.toLowerCase().contains(q) ||
              s.lastPreview.toLowerCase().contains(q) ||
              s.messages.any((m) => m.content.toLowerCase().contains(q)))
          .toList();
    }
    return list;
  }

  Future<void> _openChat(ChatSession session) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChatScreen(sessionId: session.id)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _newChat() async {
    final c = context.read<SessionController>();
    final session = await c.createSession();
    if (!mounted) return;
    await _openChat(session);
  }

  Future<void> _showActions(ChatSession session) async {
    final c = context.read<SessionController>();
    final pal = context.tg;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                session.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                color: pal.secondaryText,
              ),
              title: Text(session.pinned ? '取消重要' : '标为重要'),
              onTap: () async {
                Navigator.pop(ctx);
                await c.togglePin(session.id);
              },
            ),
            ListTile(
              leading: Icon(Icons.drive_file_rename_outline, color: pal.secondaryText),
              title: const Text('重命名'),
              onTap: () async {
                Navigator.pop(ctx);
                await _rename(session);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: pal.danger),
              title: Text('删除会话', style: TextStyle(color: pal.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                await _confirmDelete(session);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(ChatSession session) async {
    final ctrl = TextEditingController(text: session.title);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名会话'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '会话名称'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.trim().isEmpty || !mounted) return;
    await context.read<SessionController>().renameSession(session.id, name);
  }

  Future<void> _confirmDelete(ChatSession session) async {
    final danger = context.tg.danger;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除会话'),
        content: Text('「${session.title}」及其消息将被删除，此操作不可撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<SessionController>().deleteSession(session.id);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final sessionController = context.watch<SessionController>();
    final sessions = _visible(sessionController);

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              children: [
                _TopBar(
                  searching: _searching,
                  controller: _searchCtrl,
                  onQuery: (v) {
                setState(() => _query = v);
                // 会话消息平时不在内存里（分片存储），搜索时按需读回来。
                if (v.trim().isNotEmpty) {
                  context.read<SessionController>().ensureMessagesLoaded();
                }
              },
                  onToggleSearch: () {
                    setState(() {
                      _searching = !_searching;
                      if (!_searching) {
                        _query = '';
                        _searchCtrl.clear();
                      }
                    });
                  },
                  onCloseSearch: () {
                    setState(() {
                      _searching = false;
                      _query = '';
                      _searchCtrl.clear();
                    });
                  },
                ),
                if (!_searching) _buildTabs(p),
                Container(height: 0.5, color: p.divider),
                Expanded(
                  child: sessions.isEmpty
                      ? _EmptyChats(searching: _query.isNotEmpty, onCreate: _newChat)
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 96),
                          itemCount: sessions.length,
                          itemBuilder: (context, index) {
                            final s = sessions[index];
                            return _DialogRow(
                              session: s,
                              onTap: () => _openChat(s),
                              onLongPress: () => _showActions(s),
                            );
                          },
                        ),
                ),
              ],
            ),
            Positioned(
              right: 16,
              bottom: 20,
              child: _NewChatFab(onTap: _newChat),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabs(TgPalette p) {
    return Container(
      color: p.appBar,
      height: 44,
      child: Row(
        children: List.generate(_tabs.length, (i) {
          final selected = _tab == i;
          return GestureDetector(
            onTap: () => setState(() => _tab = i),
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: 108,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Expanded(
                    child: Center(
                      child: Text(
                        _tabs[i],
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? p.accent : p.secondaryText,
                        ),
                      ),
                    ),
                  ),
                  AnimatedContainer(
                    duration: TgMotion.fast,
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 22),
                    decoration: BoxDecoration(
                      color: selected ? p.accent : Colors.transparent,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.searching,
    required this.controller,
    required this.onQuery,
    required this.onToggleSearch,
    required this.onCloseSearch,
  });

  final bool searching;
  final TextEditingController controller;
  final ValueChanged<String> onQuery;
  final VoidCallback onToggleSearch;
  final VoidCallback onCloseSearch;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Container(
      color: p.appBar,
      height: 56,
      padding: const EdgeInsets.only(left: 4, right: 4),
      child: Row(
        children: [
          if (searching)
            IconButton(
              onPressed: onCloseSearch,
              icon: Icon(Icons.arrow_back, size: 22, color: p.primaryText),
            )
          else
            const SizedBox(width: 12),
          Expanded(
            child: searching
                ? TextField(
                    controller: controller,
                    autofocus: true,
                    onChanged: onQuery,
                    style: TextStyle(fontSize: 16, color: p.primaryText),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '搜索会话与消息',
                      filled: true,
                      fillColor: p.searchField,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  )
                : Text(
                    'yu.ai',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: p.primaryText,
                      letterSpacing: -0.2,
                    ),
                  ),
          ),
          if (!searching)
            IconButton(
              onPressed: onToggleSearch,
              icon: Icon(Icons.search, size: 24, color: p.secondaryText),
            ),
        ],
      ),
    );
  }
}

/// 会话行：76dp 高、56dp 头像、末条消息预览、时间、置顶图钉。
class _DialogRow extends StatelessWidget {
  const _DialogRow({
    required this.session,
    required this.onTap,
    required this.onLongPress,
  });

  final ChatSession session;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    // 会话可能已经被「退役」从内存卸载，用元数据里存的预览兜底。
    final last = session.messages.isEmpty ? null : session.messages.last;
    final preview = last != null
        ? (last.role.code == 'user' ? '我：${last.content}' : last.content)
        : (session.lastPreview.isEmpty ? '还没有消息' : session.lastPreview);
    final time = DateTime.fromMillisecondsSinceEpoch(session.updatedAtMs);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      highlightColor: p.pressedRow,
      child: SizedBox(
        height: TgSize.rowHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              TgAvatar(name: session.title, size: TgSize.avatar),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            session.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w600,
                              color: p.primaryText,
                              height: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          TgTime.listTime(time),
                          style: TextStyle(fontSize: 12, color: p.secondaryText),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview.replaceAll('\n', ' '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: p.secondaryText,
                              height: 1.2,
                            ),
                          ),
                        ),
                        if (session.unreadCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            constraints: const BoxConstraints(minWidth: 20),
                            height: 20,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: p.accent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              session.unreadCount > 99
                                  ? '99+'
                                  : '${session.unreadCount}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ] else if (session.pinned) ...[
                          const SizedBox(width: 8),
                          Icon(Icons.push_pin, size: 15, color: p.secondaryText),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewChatFab extends StatelessWidget {
  const _NewChatFab({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: p.accent,
          shape: BoxShape.circle,
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 8,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: const Icon(Icons.edit_outlined, size: 24, color: Colors.white),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats({required this.searching, required this.onCreate});

  final bool searching;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            searching ? Icons.search_off : Icons.forum_outlined,
            size: 56,
            color: p.secondaryText.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 14),
          Text(
            searching ? '没有匹配的会话' : '还没有会话',
            style: TextStyle(fontSize: 16, color: p.primaryText),
          ),
          const SizedBox(height: 6),
          Text(
            searching ? '换个关键词试试' : '点右下角开始第一段对话',
            style: TextStyle(fontSize: 13, color: p.secondaryText),
          ),
          if (!searching) ...[
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建对话'),
            ),
          ],
        ],
      ),
    );
  }
}
