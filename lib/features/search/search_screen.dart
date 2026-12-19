import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/chat_group.dart';
import '../../models/contact.dart';
import '../../state/chat_store.dart';
import '../chat/chat_screen.dart';

/// 全局搜索：联系人、群聊、本机聊天记录一起搜。
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  void _onChanged() {
    final next = _controller.text.trim();
    if (next != _query) setState(() => _query = next);
  }

  void _openChat(String conversationId, {String? focusMsgId}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatScreen(
        conversationId: conversationId,
        focusMsgId: focusMsgId,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();

    final contacts = store.searchContacts(_query);
    final groups = store.searchGroups(_query);
    final hits = store.searchMessages(_query);
    final empty = _query.isNotEmpty &&
        contacts.isEmpty &&
        groups.isEmpty &&
        hits.isEmpty;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: p.primaryText),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: p.searchField,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(Icons.search, size: 18, color: p.secondaryText),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: p.primaryText, fontSize: 15),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '搜联系人、群、聊天记录',
                    hintStyle: TextStyle(color: p.secondaryText, fontSize: 14),
                  ),
                ),
              ),
              if (_query.isNotEmpty)
                GestureDetector(
                  onTap: () => _controller.clear(),
                  child: Icon(Icons.close, size: 18, color: p.secondaryText),
                ),
            ],
          ),
        ),
        actions: const [SizedBox(width: 12)],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: _query.isEmpty
          ? _hint(p, '输入关键词开始搜索')
          : empty
              ? _hint(p, '没有找到「$_query」')
              : ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 24),
                  children: [
                    if (contacts.isNotEmpty) ...[
                      _section(p, '联系人'),
                      for (final contact in contacts)
                        _contactRow(context, p, store, contact),
                    ],
                    if (groups.isNotEmpty) ...[
                      _section(p, '群聊'),
                      for (final group in groups)
                        _groupRow(context, p, store, group),
                    ],
                    if (hits.isNotEmpty) ...[
                      _section(p, '聊天记录（${hits.length}）'),
                      for (final hit in hits) _hitRow(context, p, hit),
                    ],
                  ],
                ),
    );
  }

  Widget _hint(TgPalette p, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.secondaryText, fontSize: 14),
          ),
        ),
      );

  Widget _section(TgPalette p, String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Text(
          title,
          style: TextStyle(
            color: p.secondaryText,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _contactRow(
    BuildContext context,
    TgPalette p,
    ChatStore store,
    Contact contact,
  ) {
    return InkWell(
      onTap: () {
        final conversation = store.ensureDm(contact.uid);
        _openChat(conversation.id);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            TgAvatar(
              name: contact.displayName,
              size: 40,
              colorSeed: contact.seed,
              uid: contact.uid,
              showOnline: contact.online,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    contact.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.primaryText, fontSize: 15),
                  ),
                  Text(
                    contact.uid,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.secondaryText,
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
            Text(
              contact.isFriend ? '好友' : '陌生人',
              style: TextStyle(color: p.secondaryText, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupRow(
    BuildContext context,
    TgPalette p,
    ChatStore store,
    ChatGroup group,
  ) {
    return InkWell(
      onTap: () {
        final conversation = store.ensureGroup(group);
        _openChat(conversation.id);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            TgAvatar(name: group.name, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.primaryText, fontSize: 15),
                  ),
                  Text(
                    '${group.id} · ${group.members} 人',
                    style: TextStyle(color: p.secondaryText, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hitRow(BuildContext context, TgPalette p, MessageHit hit) {
    return InkWell(
      onTap: () => _openChat(
        hit.conversation.id,
        focusMsgId: hit.message.msgId,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TgAvatar(name: hit.title, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          hit.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.primaryText,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        TgTime.listTime(hit.message.time),
                        style:
                            TextStyle(color: p.secondaryText, fontSize: 11.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  _snippet(p, hit.message.content, _query),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 命中的关键词标成主题色，前后各留一点上下文。
  Widget _snippet(TgPalette p, String text, String query) {
    final lower = text.toLowerCase();
    final index = lower.indexOf(query.toLowerCase());
    if (index < 0) {
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.secondaryText, fontSize: 13),
      );
    }
    final start = (index - 18).clamp(0, text.length);
    final end = (index + query.length + 40).clamp(0, text.length);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < text.length ? '…' : '';
    final before = text.substring(start, index);
    final match = text.substring(index, index + query.length);
    final after = text.substring(index + query.length, end);

    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '$prefix$before'),
        TextSpan(
          text: match,
          style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
        ),
        TextSpan(text: '$after$suffix'),
      ]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: p.secondaryText, fontSize: 13, height: 1.35),
    );
  }
}
