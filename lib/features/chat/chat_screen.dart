import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/media/media_store.dart';
import '../../core/net/frames.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/message.dart';
import '../../state/chat_store.dart';
import '../../state/im_client.dart';

/// 一对一 / 群聊聊天页。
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
  bool _sendingFile = false;

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
    final im = context.read<ImClient>();
    im.activeConversationId = widget.conversationId;
    context.read<ChatStore>().markRead(widget.conversationId);
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  @override
  void dispose() {
    final im = context.read<ImClient>();
    if (im.activeConversationId == widget.conversationId) {
      im.activeConversationId = null;
    }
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

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final error = validateText(text);
    if (error != null) {
      _toast(error);
      return;
    }
    _input.clear();
    try {
      await context.read<ImClient>().sendText(widget.conversationId, text);
    } on OctProtocolException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('发送失败：$e');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  Future<void> _pickAndSend() async {
    if (_sendingFile) return;
    final client = context.read<ImClient>();
    final picked = await MediaStore.pick(MediaKind.image);
    if (picked == null) return;
    if (!mounted) return;
    setState(() => _sendingFile = true);
    try {
      await client.sendFile(
            widget.conversationId,
            File(picked.path),
            fileName: picked.path.split(RegExp(r'[\\/]')).last,
            mime: picked.mime,
          );
      _toast('已上传');
    } on OctProtocolException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('发送失败：$e');
    } finally {
      if (mounted) setState(() => _sendingFile = false);
    }
  }

  Future<void> _download(Message message) async {
    try {
      await context.read<ImClient>().downloadAttachment(
            widget.conversationId,
            message,
          );
      _toast('已下载');
    } on OctProtocolException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('下载失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    final conversation = store.conversationOf(widget.conversationId);
    final isGroup = conversation?.isGroup ?? false;
    final contact = conversation == null || isGroup
        ? null
        : store.contactOf(conversation.peerUid);
    final title = conversation == null ? '聊天' : store.titleOf(conversation);
    final subtitle = isGroup
        ? '${store.groupOf(conversation!.groupId)?.members ?? 0} 人'
        : (contact == null
            ? ''
            : (contact.isFriend
                ? (contact.online ? '在线' : '好友')
                : '陌生人 · 仅文本'));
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
            TgAvatar(
              name: title,
              size: 36,
              colorSeed: contact?.seed,
              showOnline: contact != null && contact.online,
            ),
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
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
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
      rows.add(_Bubble(
        message: message,
        onDownload: () => _download(message),
      ));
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
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                onPressed: _sendingFile ? null : _pickAndSend,
                icon: _sendingFile
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: p.secondaryText,
                        ),
                      )
                    : Icon(Icons.image_outlined, color: p.secondaryText),
                tooltip: '发送图片',
              ),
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
    final conversation = context.read<ChatStore>().conversationOf(
          widget.conversationId,
        );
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
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.delete_outline, color: sheetContext.tg.danger),
              title: Text(
                '清空聊天记录',
                style: TextStyle(color: sheetContext.tg.danger),
              ),
              onTap: () => Navigator.of(sheetContext).pop('clear'),
            ),
            if (conversation?.isGroup == true)
              ListTile(
                leading: Icon(Icons.logout, color: sheetContext.tg.danger),
                title: Text(
                  '退出群聊',
                  style: TextStyle(color: sheetContext.tg.danger),
                ),
                onTap: () => Navigator.of(sheetContext).pop('leave'),
              ),
            ListTile(
              title: Text(
                '取消',
                style: TextStyle(color: sheetContext.tg.secondaryText),
              ),
              onTap: () => Navigator.of(sheetContext).pop(),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (!context.mounted) return;
    if (action == 'clear') {
      context.read<ChatStore>().clearHistory(widget.conversationId);
    } else if (action == 'leave' && conversation != null) {
      try {
        await context.read<ImClient>().leaveGroup(conversation.groupId);
        if (!context.mounted) return;
        Navigator.of(context).maybePop();
      } on OctProtocolException catch (e) {
        _toast(e.message);
      }
    }
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.onDownload});

  final Message message;
  final VoidCallback onDownload;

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
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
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
            _content(context, fg),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  TgTime.clock(message.time),
                  style: TextStyle(color: timeColor, fontSize: 11, height: 1.2),
                ),
                if (out) ...[
                  const SizedBox(width: 4),
                  Icon(
                    switch (message.state) {
                      DeliveryState.sending => Icons.schedule,
                      DeliveryState.queued => Icons.cloud_upload_outlined,
                      DeliveryState.failed => Icons.error_outline,
                      DeliveryState.sent => Icons.done,
                    },
                    size: 12,
                    color: message.state == DeliveryState.failed
                        ? p.danger
                        : timeColor,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, Color fg) {
    final p = context.tg;
    switch (message.kind) {
      case MessageKind.text:
        return Text(
          message.content,
          style: TextStyle(color: fg, fontSize: 15, height: 1.35),
        );

      case MessageKind.image:
        final path = message.content;
        final hasLocal = path.isNotEmpty && File(path).existsSync();
        if (hasLocal) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(path),
              width: 200,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _downloadTile(context, '图片'),
            ),
          );
        }
        return _downloadTile(context, '图片');

      case MessageKind.file:
        return InkWell(
          onTap: onDownload,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.insert_drive_file_outlined, size: 22, color: fg),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: Text(
                        message.fileName ?? '文件',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg, fontSize: 14),
                      ),
                    ),
                    Text(
                      _sizeLabel(message.fileSize ?? 0),
                      style: TextStyle(
                        color: fg.withValues(alpha: 0.7),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
    }
  }

  Widget _downloadTile(BuildContext context, String label) {
    final p = context.tg;
    return InkWell(
      onTap: onDownload,
      child: Container(
        width: 180,
        height: 120,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surface.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.download_outlined, size: 26, color: p.accent),
            const SizedBox(height: 6),
            Text(
              '点击下载$label',
              style: TextStyle(color: p.secondaryText, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  static String _sizeLabel(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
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
