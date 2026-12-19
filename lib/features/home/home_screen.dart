import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/contact.dart';
import '../../models/conversation.dart';
import '../../state/chat_store.dart';
import '../chat/chat_screen.dart';
import '../search/search_screen.dart';

/// 会话列表。
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    final conversations = store.conversations;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
        title: Text(
          '消息',
          style: TextStyle(
            color: p.primaryText,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '搜索',
            icon: Icon(Icons.search, color: p.secondaryText),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SearchScreen()),
            ),
          ),
          IconButton(
            tooltip: '新建聊天',
            icon: Icon(Icons.edit_outlined, color: p.secondaryText),
            onPressed: () => _startChat(context),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: conversations.isEmpty
          ? _EmptyState(onCreate: () => _startChat(context))
          : ListView.separated(
              itemCount: conversations.length,
              separatorBuilder: (_, _) => Padding(
                padding: const EdgeInsets.only(left: 84),
                child: Container(height: 0.5, color: p.divider),
              ),
              itemBuilder: (context, i) {
                final conversation = conversations[i];
                final contact = conversation.isGroup
                    ? null
                    : store.contactOf(conversation.peerUid);
                return _ConversationRow(
                  conversation: conversation,
                  title: store.titleOf(conversation),
                  subtitle: contact == null
                      ? null
                      : (contact.isFriend ? '好友' : '陌生人'),
                  online: contact?.online ?? false,
                  showOnline: contact != null,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ChatScreen(
                        conversationId: conversation.id,
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _startChat(BuildContext context) async {
    final store = context.read<ChatStore>();
    final friends = store.friends;
    if (friends.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('还没有好友，先去「通讯录」加好友')),
      );
      return;
    }
    final picked = await showModalBottomSheet<Contact>(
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
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: sheetContext.tg.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              title: Text(
                '选择好友',
                style: TextStyle(
                  color: sheetContext.tg.primaryText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final c in friends)
                    ListTile(
                      leading: TgAvatar(
                        name: c.displayName,
                        size: 40,
                        colorSeed: c.seed,
                        showOnline: c.online,
                        uid: c.uid,
                      ),
                      title: Text(
                        c.displayName,
                        style: TextStyle(color: sheetContext.tg.primaryText),
                      ),
                      onTap: () => Navigator.of(sheetContext).pop(c),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    final conversation = store.ensureDm(picked.uid);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversation.id),
      ),
    );
  }
}

class _ConversationRow extends StatelessWidget {
  const _ConversationRow({
    required this.conversation,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.online = false,
    this.showOnline = false,
  });

  final Conversation conversation;
  final String title;
  final String? subtitle;
  final bool online;
  final bool showOnline;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final hasUnread = conversation.unread > 0;
    final preview = conversation.lastPreview;

    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: TgSize.rowHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Stack(
                children: [
                  TgAvatar(
                    name: title,
                    size: TgSize.avatar,
                    showOnline: showOnline && online,
                  ),
                  if (conversation.isGroup)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: p.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: p.background, width: 2),
                        ),
                        child: const Icon(
                          Icons.groups,
                          size: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.primaryText,
                              fontSize: 16,
                              fontWeight: hasUnread
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (conversation.lastTimestampMs > 0)
                          Text(
                            TgTime.listTime(conversation.lastTime),
                            style: TextStyle(
                              color: hasUnread ? p.accent : p.secondaryText,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview.isEmpty
                                ? (subtitle ?? '还没有消息')
                                : preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.secondaryText,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        if (hasUnread) ...[
                          const SizedBox(width: 8),
                          Container(
                            constraints: const BoxConstraints(minWidth: 20),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.badge,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              conversation.unread > 99
                                  ? '99+'
                                  : '${conversation.unread}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                height: 1.4,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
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

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(Icons.forum_outlined, size: 34, color: p.accent),
          ),
          const SizedBox(height: 18),
          Text(
            '还没有会话',
            style: TextStyle(
              color: p.primaryText,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '去通讯录加好友，或新建一个群聊',
            style: TextStyle(color: p.secondaryText, fontSize: 14),
          ),
          const SizedBox(height: 18),
          TextButton.icon(
            onPressed: onCreate,
            icon: Icon(Icons.add, size: 18, color: p.accent),
            label: Text('开始聊天', style: TextStyle(color: p.accent)),
          ),
        ],
      ),
    );
  }
}
