import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/message.dart';
import '../../state/chat_store.dart';

/// 一对一聊天页。
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.conversationId});

  final String conversationId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  bool _canSend = false;

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<ChatStore>().markRead(widget.conversationId);
      _jumpToBottom();
    });
  }

  @override
  void dispose() {
    _input
      ..removeListener(_onInputChanged)
      ..dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    final can = _input.text.trim().isNotEmpty;
    if (can != _canSend) setState(() => _canSend = can);
  }

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    await context.read<ChatStore>().sendText(widget.conversationId, text);
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    final conversation = store.conversationOf(widget.conversationId);
    final contact = conversation == null
        ? null
        : store.contactOf(conversation.contactId);
    final title = contact?.name ?? '聊天';
    final messages = store.messagesOf(widget.conversationId);

    return Scaffold(
      backgroundColor: p.chatTop,
      appBar: AppBar(
        backgroundColor: p.appBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: p.primaryText),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Row(
          children: [
            TgAvatar(name: title, size: 36, colorSeed: contact?.seed),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.primaryText,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if ((contact?.note ?? '').isNotEmpty)
                    Text(
                      contact!.note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.secondaryText, fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '清空聊天记录',
            icon: Icon(Icons.more_horiz, color: p.secondaryText),
            onPressed: () => _showActions(context),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: p.divider),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? _ChatEmpty(title: title)
                : _buildMessageList(messages),
          ),
          _buildComposer(context),
        ],
      ),
    );
  }

  Widget _buildMessageList(List<Message> messages) {
    // 把「日期胶囊」和消息摊平成一个可直接建列表的行数组。
    final rows = <Widget>[];
    DateTime? lastDay;
    for (final message in messages) {
      final day = DateTime(
        message.time.year,
        message.time.month,
        message.time.day,
      );
      if (lastDay == null || day != lastDay) {
        rows.add(TgChip(text: TgTime.dateChip(message.time)));
        lastDay = day;
      }
      rows.add(_Bubble(message: message));
    }

    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i],
    );
  }

  Widget _buildComposer(BuildContext context) {
    final p = context.tg;
    return Container(
      decoration: BoxDecoration(
        color: p.inputBackground,
        border: Border(top: BorderSide(color: p.divider, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: p.searchField,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 5,
                    textInputAction: TextInputAction.newline,
                    style: TextStyle(color: p.primaryText, fontSize: 15),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: '发消息',
                      hintStyle:
                          TextStyle(color: p.secondaryText, fontSize: 15),
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _canSend ? _send : null,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _canSend ? p.accent : p.pressedRow,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.arrow_upward,
                    size: 20,
                    color: _canSend ? Colors.white : p.secondaryText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showActions(BuildContext context) async {
    final p = context.tg;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.delete_outline, color: sheetContext.tg.danger),
              title: Text(
                '清空聊天记录',
                style: TextStyle(color: sheetContext.tg.danger),
              ),
              onTap: () => Navigator.of(sheetContext).pop(true),
            ),
            ListTile(
              title: Text(
                '取消',
                style: TextStyle(color: sheetContext.tg.secondaryText),
              ),
              onTap: () => Navigator.of(sheetContext).pop(false),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<ChatStore>().clearHistory(widget.conversationId);
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final out = message.outgoing;
    final bg = out ? p.outBubble : p.inBubble;
    final fg = out ? p.outBubbleText : p.inBubbleText;
    final timeColor = out ? p.outTime : p.inTime;

    return Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(12, 8, 10, 6),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * TgSize.maxBubbleFactor,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(TgSize.bubbleRadius),
            topRight: const Radius.circular(TgSize.bubbleRadius),
            bottomLeft: Radius.circular(
              out ? TgSize.bubbleRadius : TgSize.bubbleRadius / 3,
            ),
            bottomRight: Radius.circular(
              out ? TgSize.bubbleRadius / 3 : TgSize.bubbleRadius,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.isDark ? 0.25 : 0.05),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              message.content,
              style: TextStyle(color: fg, fontSize: 15, height: 1.35),
            ),
            const SizedBox(height: 2),
            Text(
              TgTime.clock(message.time),
              style: TextStyle(color: timeColor, fontSize: 11, height: 1.2),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatEmpty extends StatelessWidget {
  const _ChatEmpty({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Text(
          '和 $title 的对话还没有开始',
          textAlign: TextAlign.center,
          style: TextStyle(color: p.secondaryText, fontSize: 14),
        ),
      ),
    );
  }
}
