import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/media/media_bridge.dart';
import '../../core/media/media_store.dart';
import '../../core/net/frames.dart';
import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/contact.dart';
import '../../models/message.dart';
import '../../state/chat_store.dart';
import '../../state/favorites_store.dart';
import '../../state/im_client.dart';
import '../../state/outbox.dart';
import '../../state/settings_controller.dart';
import 'forward_sheet.dart';
import 'media_viewer.dart';
import 'select_actions.dart';

/// 一对一 / 群聊聊天页。
///
/// 发消息不在这里等网络：交给 [Outbox]，页面销毁、切后台都不影响发送。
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
  bool _selecting = false;
  final Set<String> _selected = {};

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

  // ---------------------------------------------------------------- 发送

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final outbox = context.read<Outbox>();
    _input.clear();
    try {
      await outbox.sendText(widget.conversationId, text);
    } on OctProtocolException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('发送失败：$e');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  Future<void> _pickAttach() async {
    final kind = await showModalBottomSheet<MediaKind>(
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
            ListTile(
              leading: Icon(Icons.image_outlined, color: sheetContext.tg.accent),
              title: Text('图片', style: TextStyle(color: sheetContext.tg.primaryText)),
              onTap: () => Navigator.of(sheetContext).pop(MediaKind.image),
            ),
            ListTile(
              leading: Icon(Icons.videocam_outlined, color: sheetContext.tg.accent),
              title: Text('视频', style: TextStyle(color: sheetContext.tg.primaryText)),
              onTap: () => Navigator.of(sheetContext).pop(MediaKind.video),
            ),
            ListTile(
              leading: Icon(Icons.attach_file, color: sheetContext.tg.accent),
              title: Text('文件', style: TextStyle(color: sheetContext.tg.primaryText)),
              onTap: () => Navigator.of(sheetContext).pop(MediaKind.file),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;

    final picked = await MediaStore.pick(kind);
    if (picked == null || !mounted) return;
    if (picked.size > OctLimits.maxFileBytes) {
      _toast('文件超过 64 MB，发不了');
      await MediaStore.delete(picked.path);
      return;
    }
    try {
      await context.read<Outbox>().sendPicked(widget.conversationId, picked);
    } on OctProtocolException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('发送失败：$e');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  /// 附件不在本机时先下载；返回本地路径，失败返回 null。
  Future<String?> _ensureLocal(Message message, {bool quiet = false}) async {
    final existing = message.content;
    if (existing.isNotEmpty && File(existing).existsSync()) return existing;

    final im = context.read<ImClient>();
    final store = context.read<ChatStore>();
    try {
      final path = await im.downloadAttachment(
        widget.conversationId,
        message,
        onProgress: (received, total) {
          if (total > 0) {
            store.setMessageProgress(
              widget.conversationId,
              message.msgId,
              received / total,
            );
          }
        },
      );
      store.setMessageProgress(widget.conversationId, message.msgId, 0);
      return path;
    } on OctProtocolException catch (e) {
      store.setMessageProgress(widget.conversationId, message.msgId, 0);
      if (!quiet) _toast(e.message);
      return null;
    } catch (e) {
      store.setMessageProgress(widget.conversationId, message.msgId, 0);
      if (!quiet) _toast('下载失败：$e');
      return null;
    }
  }

  Future<void> _openMessage(Message message) async {
    if (message.state == DeliveryState.failed) {
      context.read<Outbox>().retry(message.msgId);
      return;
    }
    if (message.kind == MessageKind.text) return;

    final path = await _ensureLocal(message);
    if (path == null || !mounted) return;
    final mime = message.mime ?? 'application/octet-stream';
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MediaViewerScreen(
        path: path,
        title: message.fileName ??
            (message.kind == MessageKind.image ? '图片' : '文件'),
        mime: mime,
        isImage: message.kind == MessageKind.image,
        isVideo: message.kind == MessageKind.video,
      ),
    ));
  }

  // ---------------------------------------------------------------- 多选

  void _enterSelect(Message message) {
    final key = message.msgId.isNotEmpty ? message.msgId : message.id;
    setState(() {
      _selecting = true;
      _selected
        ..clear()
        ..add(key);
    });
  }

  void _toggleSelect(Message message) {
    final key = message.msgId.isNotEmpty ? message.msgId : message.id;
    setState(() {
      if (!_selected.remove(key)) _selected.add(key);
      if (_selected.isEmpty) _selecting = false;
    });
  }

  void _exitSelect() {
    if (!_selecting) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _selectAll() {
    final messages = context.read<ChatStore>().messagesOf(widget.conversationId);
    setState(() {
      _selecting = true;
      _selected
        ..clear()
        ..addAll(messages.map((m) => m.msgId.isNotEmpty ? m.msgId : m.id));
    });
  }

  List<Message> _selectedMessages(ChatStore store) {
    final messages = store.messagesOf(widget.conversationId);
    final picked = <Message>[];
    for (final message in messages) {
      final key = message.msgId.isNotEmpty ? message.msgId : message.id;
      if (_selected.contains(key)) picked.add(message);
    }
    return picked;
  }

  // ---------------------------------------------------------------- 批量操作

  Future<void> _forwardSelected() async {
    final store = context.read<ChatStore>();
    final messages = _selectedMessages(store);
    if (messages.isEmpty) return;
    final conversation = store.conversationOf(widget.conversationId);

    final result = await showForwardSheet(
      context,
      conversations: store.conversations,
      titleOf: store.titleOf,
      excludeId: widget.conversationId,
      count: messages.length,
    );
    if (result == null || !mounted) return;

    final outbox = context.read<Outbox>();
    final im = context.read<ImClient>();
    var sent = 0;
    var skipped = 0;

    if (result.merged) {
      final source = conversation == null ? '聊天' : store.titleOf(conversation);
      final lines = <String>[];
      for (final message in messages) {
        lines.add('${message.outgoing ? '我' : '对方'}：${_plainText(message)}');
      }
      try {
        await outbox.sendText(
          result.targetId,
          '【合并转发 · $source】\n${lines.join('\n')}',
        );
        sent = messages.length;
      } catch (_) {
        skipped = messages.length;
      }
    } else {
      for (final message in messages) {
        try {
          if (message.kind == MessageKind.text) {
            await outbox.sendText(result.targetId, message.content);
            sent++;
            continue;
          }
          var path = message.content;
          if (path.isEmpty || !File(path).existsSync()) {
            path = await im.downloadAttachment(widget.conversationId, message);
          }
          if (path.isEmpty) {
            skipped++;
            continue;
          }
          await outbox.sendAttachment(
            result.targetId,
            path: path,
            fileName: message.fileName ?? MediaStore.nameOf(path),
            mime: message.mime ?? 'application/octet-stream',
            size: message.fileSize ?? 0,
          );
          sent++;
        } catch (_) {
          skipped++;
        }
      }
    }

    if (!mounted) return;
    _exitSelect();
    _toast(skipped == 0 ? '已转发 $sent 条' : '已转发 $sent 条，$skipped 条没发出去');
  }

  Future<void> _favoriteSelected() async {
    final store = context.read<ChatStore>();
    final favorites = context.read<FavoritesStore>();
    final messages = _selectedMessages(store);
    if (messages.isEmpty) return;
    final conversation = store.conversationOf(widget.conversationId);
    final title = conversation == null ? '聊天' : store.titleOf(conversation);

    var added = 0;
    for (final message in messages) {
      final ok = await favorites.add(
        message: message,
        conversationId: widget.conversationId,
        conversationTitle: title,
        sender: message.outgoing ? '我' : '对方',
      );
      if (ok) added++;
    }
    if (!mounted) return;
    _exitSelect();
    _toast(added == 0 ? '这些消息已经收藏过了' : '已收藏 $added 条');
  }

  Future<void> _copySelected() async {
    final messages = _selectedMessages(context.read<ChatStore>());
    final texts = messages
        .where((m) => m.kind == MessageKind.text && m.content.isNotEmpty)
        .map((m) => m.content)
        .toList();
    if (texts.isEmpty) {
      _toast('选中的消息里没有文字');
      return;
    }
    _exitSelect();
    await copyText(context, texts.join('\n'));
  }

  Future<void> _saveSelected() async {
    final messages = _selectedMessages(context.read<ChatStore>());
    final attachments =
        messages.where((m) => m.kind != MessageKind.text).toList();
    if (attachments.isEmpty) {
      _toast('选中的消息里没有附件');
      return;
    }

    var saved = 0;
    for (final message in attachments) {
      final path = await _ensureLocal(message, quiet: true);
      if (path == null) continue;
      final where = await MediaBridge.saveToDownloads(
        path: path,
        fileName: message.fileName ?? MediaStore.nameOf(path),
        mime: message.mime ?? 'application/octet-stream',
      );
      if (where != null) saved++;
    }
    if (!mounted) return;
    _exitSelect();
    _toast(saved == 0 ? '保存失败' : '已保存 $saved 个附件到下载目录');
  }

  Future<void> _deleteSelected() async {
    final store = context.read<ChatStore>();
    final outbox = context.read<Outbox>();
    final messages = _selectedMessages(store);
    if (messages.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除消息'),
        content: Text('在本机删除选中的 ${messages.length} 条消息？对方那边不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final keys = <String>{};
    for (final message in messages) {
      final key = message.msgId.isNotEmpty ? message.msgId : message.id;
      keys.add(key);
      if (message.state == DeliveryState.failed ||
          message.state == DeliveryState.queued) {
        await outbox.drop(message.msgId);
      }
    }
    store.deleteMessages(widget.conversationId, keys);
    if (!mounted) return;
    _exitSelect();
  }

  static String _plainText(Message message) {
    return switch (message.kind) {
      MessageKind.text => message.content,
      MessageKind.image => '[图片]',
      MessageKind.video => '[视频]',
      MessageKind.file => '[文件] ${message.fileName ?? ''}'.trim(),
    };
  }

  // ---------------------------------------------------------------- 界面

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final store = context.watch<ChatStore>();
    final settings = context.watch<SettingsController>();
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
      appBar: _selecting
          ? _selectionBar(context)
          : _normalBar(context, p, title, subtitle, contact),
      body: Stack(
        children: [
          Positioned.fill(child: _background(settings)),
          Column(
            children: [
              Expanded(
                child: messages.isEmpty
                    ? _ChatEmpty(title: title)
                    : _buildMessageList(messages),
              ),
              if (_selecting)
                SelectActions(
                  count: _selected.length,
                  hasAttachment: _selectedMessages(store)
                      .any((m) => m.kind != MessageKind.text),
                  onForward: _forwardSelected,
                  onFavorite: _favoriteSelected,
                  onCopy: _copySelected,
                  onSave: _saveSelected,
                  onDelete: _deleteSelected,
                )
              else
                _buildComposer(context),
            ],
          ),
        ],
      ),
    );
  }

  Widget _background(SettingsController settings) {
    if (!settings.hasChatWallpaper) return const SizedBox.shrink();
    final p = context.tg;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(
          File(settings.chatWallpaper),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
        // 保证气泡和文字在花哨背景上也看得清。
        Container(
          color: p.isDark
              ? Colors.black.withValues(alpha: 0.45)
              : Colors.white.withValues(alpha: 0.55),
        ),
      ],
    );
  }

  PreferredSizeWidget _selectionBar(BuildContext context) {
    final p = context.tg;
    return AppBar(
      backgroundColor: p.appBar,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        icon: Icon(Icons.close, color: p.primaryText),
        onPressed: _exitSelect,
      ),
      title: Text(
        '已选 ${_selected.length} 条',
        style: TextStyle(color: p.primaryText, fontSize: 16),
      ),
      actions: [
        TextButton(
          onPressed: _selectAll,
          child: Text('全选', style: TextStyle(color: p.accent)),
        ),
        const SizedBox(width: 4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(0.5),
        child: Container(height: 0.5, color: p.divider),
      ),
    );
  }

  PreferredSizeWidget _normalBar(
    BuildContext context,
    TgPalette p,
    String title,
    String subtitle,
    Contact? contact,
  ) {
    return AppBar(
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
            showOnline: contact?.online ?? false,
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
          tooltip: '更多',
          icon: Icon(Icons.more_horiz, color: p.secondaryText),
          onPressed: () => _showActions(context),
        ),
        const SizedBox(width: 4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(0.5),
        child: Container(height: 0.5, color: p.divider),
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
      final key = message.msgId.isNotEmpty ? message.msgId : message.id;
      rows.add(_Bubble(
        message: message,
        selected: _selecting && _selected.contains(key),
        selecting: _selecting,
        onTap: () {
          if (_selecting) {
            _toggleSelect(message);
          } else {
            _openMessage(message);
          }
        },
        onLongPress: () => _enterSelect(message),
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
                onPressed: _pickAttach,
                icon: Icon(Icons.attach_file, color: p.secondaryText),
                tooltip: '发送图片 / 视频 / 文件',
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
              leading: Icon(Icons.checklist, color: sheetContext.tg.accent),
              title: Text(
                '多选消息',
                style: TextStyle(color: sheetContext.tg.primaryText),
              ),
              onTap: () => Navigator.of(sheetContext).pop('select'),
            ),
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
    if (action == 'select') {
      _selectAll();
    } else if (action == 'clear') {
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
  const _Bubble({
    required this.message,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
  });

  final Message message;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final out = message.outgoing;
    final bg = out ? p.outBubble : p.inBubble;
    final fg = out ? p.outBubbleText : p.inBubbleText;
    final timeColor = out ? p.outTime : p.inTime;

    return Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        onTap: onTap,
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
            border: selected
                ? Border.all(color: p.accent, width: 2)
                : null,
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
                    style:
                        TextStyle(color: timeColor, fontSize: 11, height: 1.2),
                  ),
                  if (out) ...[
                    const SizedBox(width: 4),
                    Icon(
                      switch (message.state) {
                        DeliveryState.sending => Icons.schedule,
                        DeliveryState.queued => Icons.schedule,
                        DeliveryState.failed => Icons.error_outline,
                        DeliveryState.sent => Icons.done,
                      },
                      size: 12,
                      color: message.state == DeliveryState.failed
                          ? p.danger
                          : timeColor,
                    ),
                  ],
                  if (selecting && selected) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.check_circle, size: 13, color: p.accent),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, Color fg) {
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
            child: Stack(
              alignment: Alignment.center,
              children: [
                Image.file(
                  File(path),
                  width: 200,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => _downloadTile(context, '图片'),
                ),
                if (message.state == DeliveryState.sending)
                  _progressOverlay(context),
              ],
            ),
          );
        }
        return _downloadTile(context, '图片');

      case MessageKind.video:
        return _mediaTile(
          context,
          fg,
          icon: Icons.play_circle_outline,
          label: message.fileName ?? '视频',
          subtitle: _sizeLabel(message.fileSize ?? 0),
        );

      case MessageKind.file:
        return _mediaTile(
          context,
          fg,
          icon: Icons.insert_drive_file_outlined,
          label: message.fileName ?? '文件',
          subtitle: _sizeLabel(message.fileSize ?? 0),
        );
    }
  }

  Widget _mediaTile(
    BuildContext context,
    Color fg, {
    required IconData icon,
    required String label,
    required String subtitle,
  }) {
    final p = context.tg;
    final uploading = message.outgoing && message.state == DeliveryState.sending;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 24, color: fg),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 150),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontSize: 14),
                    ),
                  ),
                  Text(
                    subtitle.isEmpty ? '点击下载' : subtitle,
                    style: TextStyle(
                      color: fg.withValues(alpha: 0.7),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (uploading) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: message.progress > 0 ? message.progress : null,
                minHeight: 3,
                backgroundColor: fg.withValues(alpha: 0.15),
                color: p.accent,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _progressOverlay(BuildContext context) {
    return Container(
      width: 200,
      height: 60,
      alignment: Alignment.center,
      color: Colors.black.withValues(alpha: 0.35),
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: Colors.white,
          value: message.progress > 0 ? message.progress : null,
        ),
      ),
    );
  }

  Widget _downloadTile(BuildContext context, String label) {
    final p = context.tg;
    final progress = message.progress;
    return Container(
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
          if (progress > 0)
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(value: progress, strokeWidth: 2.5),
            )
          else
            Icon(Icons.download_outlined, size: 26, color: p.accent),
          const SizedBox(height: 6),
          Text(
            progress > 0 ? '${(progress * 100).round()}%' : '点击下载$label',
            style: TextStyle(color: p.secondaryText, fontSize: 12),
          ),
        ],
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
