import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/net/frames.dart';
import '../../core/net/oct_client.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/contact.dart';
import '../../state/chat_store.dart';
import '../../state/im_client.dart';
import '../chat/chat_screen.dart';

/// 通讯录：好友请求、好友、群聊。聊天要求先加好友，没有陌生人通道。
class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    final im = context.watch<ImClient>();

    final friends = store.friends;
    final groups = store.groups;
    final requests = im.friendRequests;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
        title: Text(
          '通讯录',
          style: TextStyle(
            color: p.primaryText,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '加好友',
            icon: Icon(Icons.person_add_alt, color: p.secondaryText),
            onPressed: () => _addFriend(context),
          ),
          IconButton(
            tooltip: '群聊',
            icon: Icon(Icons.groups_outlined, color: p.secondaryText),
            onPressed: () => _groupActions(context),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: ListView(
        children: [
          if (requests.isNotEmpty) ...[
            _SectionHeader(title: '好友请求'),
            for (final entry in requests.entries)
              ListTile(
                leading: TgAvatar(name: entry.value, size: 44),
                title: Text(
                  entry.value,
                  style: TextStyle(color: p.primaryText, fontSize: 15),
                ),
                subtitle: Text(
                  entry.key,
                  style: TextStyle(color: p.secondaryText, fontSize: 12),
                ),
                trailing: TextButton(
                  onPressed: () async {
                    try {
                      await context.read<ImClient>().acceptFriend(entry.key);
                    } on OctProtocolException catch (e) {
                      if (context.mounted) _toast(context, e.message);
                    }
                  },
                  child: Text('接受', style: TextStyle(color: p.accent)),
                ),
              ),
          ],
          _SectionHeader(title: '好友（${friends.length}）'),
          if (friends.isEmpty)
            _Hint(text: '还没有好友，点右上角按账号或 UID 搜一个'),
          for (final contact in friends)
            _ContactRow(contact: contact, onTap: () => _openDm(context, contact)),
          _SectionHeader(title: '群聊（${groups.length}）'),
          if (groups.isEmpty)
            _Hint(text: '还没有群，点右上角新建或加入'),
          for (final group in groups)
            ListTile(
              leading: TgAvatar(name: group.name, size: 44),
              title: Text(
                group.name,
                style: TextStyle(color: p.primaryText, fontSize: 15),
              ),
              subtitle: Text(
                '${group.id} · ${group.members} 人',
                style: TextStyle(color: p.secondaryText, fontSize: 12),
              ),
              onTap: () async {
                final conversation = store.ensureGroup(group);
                if (!context.mounted) return;
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChatScreen(conversationId: conversation.id),
                  ),
                );
              },
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  static void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openDm(BuildContext context, Contact contact) async {
    final store = context.read<ChatStore>();
    final conversation = store.ensureDm(contact.uid);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversation.id),
      ),
    );
  }

  Future<void> _addFriend(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.tg.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _AddFriendSheet(),
    );
  }

  Future<void> _groupActions(BuildContext context) async {
    final p = context.tg;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.add, color: sheetContext.tg.accent),
              title: Text('新建群聊', style: TextStyle(color: sheetContext.tg.primaryText)),
              onTap: () => Navigator.of(sheetContext).pop('create'),
            ),
            ListTile(
              leading: Icon(Icons.login, color: sheetContext.tg.accent),
              title: Text('加入群聊', style: TextStyle(color: sheetContext.tg.primaryText)),
              onTap: () => Navigator.of(sheetContext).pop('join'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;

    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final p = dialogContext.tg;
        return AlertDialog(
          backgroundColor: p.surface,
          title: Text(
            action == 'create' ? '新建群聊' : '加入群聊',
            style: TextStyle(color: p.primaryText),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: action == 'create' ? 32 : 6,
            textCapitalization: TextCapitalization.characters,
            style: TextStyle(color: p.primaryText),
            decoration: InputDecoration(
              labelText: action == 'create' ? '群名称（1–32 字）' : '群号（6 位）',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('取消', style: TextStyle(color: p.secondaryText)),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text.trim()),
              child: Text('确定', style: TextStyle(color: p.accent)),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (value == null || value.isEmpty || !context.mounted) return;

    final im = context.read<ImClient>();
    try {
      final group = action == 'create'
          ? await im.createGroup(value)
          : await im.joinGroup(value);
      if (!context.mounted) return;
      _toast(context, action == 'create' ? '群 ${group.id} 已创建' : '已加入 ${group.name}');
    } on OctProtocolException catch (e) {
      _toast(context, e.message);
    }
  }
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({required this.contact, required this.onTap});

  final Contact contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final im = context.read<ImClient>();
    return InkWell(
      onTap: onTap,
      onLongPress: contact.isFriend && !im.isGuest
          ? () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  backgroundColor: dialogContext.tg.surface,
                  title: Text(
                    '删除好友',
                    style: TextStyle(color: dialogContext.tg.primaryText),
                  ),
                  content: Text('删除后只能发文本，文件和隐私对话都不可用。'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      child: Text('取消',
                          style: TextStyle(color: dialogContext.tg.secondaryText)),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(true),
                      child: Text('删除',
                          style: TextStyle(color: dialogContext.tg.danger)),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                try {
                  await im.removeFriend(contact.uid);
                } on OctProtocolException catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(e.message)));
                  }
                }
              }
            }
          : null,
      child: SizedBox(
        height: TgSize.rowHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              TgAvatar(
                name: contact.displayName,
                size: TgSize.avatar,
                colorSeed: contact.seed,
                uid: contact.uid,
                showOnline: contact.online,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contact.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.primaryText,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      contact.isFriend
                          ? (contact.privacy ? '好友 · 支持隐私对话' : '好友')
                          : '陌生人 · 仅文本',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.secondaryText, fontSize: 13),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: p.secondaryText),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Text(
        title,
        style: TextStyle(
          color: p.secondaryText,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Text(text, style: TextStyle(color: p.secondaryText, fontSize: 13)),
    );
  }
}

/// 加好友面板：按账号或 UID 精确搜索，搜到就能直接发请求。
class _AddFriendSheet extends StatefulWidget {
  const _AddFriendSheet();

  @override
  State<_AddFriendSheet> createState() => _AddFriendSheetState();
}

class _AddFriendSheetState extends State<_AddFriendSheet> {
  final TextEditingController _query = TextEditingController();
  final Set<String> _sent = <String>{};
  List<Map<String, dynamic>> _results = const [];
  bool _busy = false;
  String? _hint;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _hint = '填账号或 UID 再搜';
      });
      return;
    }
    setState(() {
      _busy = true;
      _hint = null;
    });
    try {
      final found = await context.read<ImClient>().searchAccounts(q);
      if (!mounted) return;
      setState(() {
        _results = found;
        _hint = found.isEmpty ? '没找到这个人，检查一下账号或 UID' : null;
      });
    } on OctProtocolException catch (e) {
      if (!mounted) return;
      setState(() => _hint = e.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _hint = '搜索失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(Map<String, dynamic> user) async {
    final uid = (user['uid'] as String?) ?? '';
    if (uid.isEmpty) return;
    setState(() => _busy = true);
    try {
      await context.read<ImClient>().addFriend(uid);
      if (!mounted) return;
      setState(() => _sent.add(uid));
      _toast(context, '好友请求已发送');
    } on OctProtocolException catch (e) {
      if (mounted) _toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  '加好友',
                  style: TextStyle(
                    color: p.primaryText,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text(
                  '聊天要求先加好友。用对方的账号或 UID 精确搜索，对方同意后就能聊。',
                  style: TextStyle(color: p.secondaryText, fontSize: 12, height: 1.5),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _query,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _search(),
                        style: TextStyle(color: p.primaryText),
                        decoration: const InputDecoration(
                          labelText: '账号或 UID',
                          hintText: '例如 test01 或 TAKSZ6PQLU',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _busy ? null : _search,
                      child: Text(_busy ? '…' : '搜索'),
                    ),
                  ],
                ),
              ),
              if (_hint != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: Text(_hint!,
                      style: TextStyle(color: p.secondaryText, fontSize: 12)),
                ),
              for (final user in _results)
                Builder(builder: (context) {
                  final uid = (user['uid'] as String?) ?? '';
                  final name = (user['name'] as String?) ?? uid;
                  final username = (user['username'] as String?) ?? '';
                  final isFriend = store.contactOf(uid)?.isFriend ?? false;
                  return ListTile(
                    leading: TgAvatar(name: name, size: 40),
                    title: Text(name,
                        style: TextStyle(color: p.primaryText, fontSize: 15)),
                    subtitle: Text(
                      username.isEmpty ? uid : '$username · $uid',
                      style: TextStyle(color: p.secondaryText, fontSize: 12),
                    ),
                    trailing: isFriend
                        ? Text('已是好友',
                            style: TextStyle(color: p.secondaryText, fontSize: 12))
                        : _sent.contains(uid)
                            ? Text('已申请',
                                style:
                                    TextStyle(color: p.secondaryText, fontSize: 12))
                            : TextButton(
                                onPressed: _busy ? null : () => _add(user),
                                child: Text('加好友',
                                    style: TextStyle(color: p.accent)),
                              ),
                  );
                }),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
