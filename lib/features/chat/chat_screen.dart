import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/media/media_bridge.dart';
import '../../core/media/media_store.dart';
import '../../core/media/voice.dart';
import '../../core/net/frames.dart';
import '../../core/net/text_control.dart';
import '../../core/platform/messenger_notify.dart';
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
  const ChatScreen({
    super.key,
    required this.conversationId,
    this.focusMsgId,
  });

  final String conversationId;

  /// 从全局搜索进来时带上的消息 id，页面会尽力滚到那一条并短暂高亮。
  final String? focusMsgId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  bool _canSend = false;
  final VoiceRecorder _voice = VoiceRecorder();
  bool _recording = false;
  int _recSeconds = 0;
  Timer? _recTimer;
  bool _selecting = false;
  final Set<String> _selected = {};

  /// 当前正在引用的消息（发送后清空）。
  Message? _replyTarget;

  /// 高亮一条从搜索跳过来的消息。
  String? _highlightId;

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
    final im = context.read<ImClient>();
    im.activeConversationId = widget.conversationId;
    // 已经打开这个会话了，通知栏里属于它的那条没必要再挂着。
    unawaited(MessengerNotify.clearConversation(widget.conversationId));
    _reportRead();
    // 停在这个会话里时，来了新消息要顺手把已读位置继续往前推。
    context.read<ChatStore>().addListener(_onStoreChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.focusMsgId == null) {
        _jumpToBottom();
      } else {
        _focusOn(widget.focusMsgId!);
      }
    });
  }

  /// 清本地红点，并把已读位置报给服务端（服务端据此不再给本机补红点）。
  void _reportRead() {
    if (!mounted) return;
    final upto = context.read<ChatStore>().markRead(widget.conversationId);
    if (upto > 0) {
      unawaited(
        context.read<ImClient>().sendRead(
              conversationId: widget.conversationId,
              uptoSeq: upto,
            ),
      );
    }
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (context.read<ImClient>().activeConversationId != widget.conversationId) {
      return;
    }
    final conversation =
        context.read<ChatStore>().conversationOf(widget.conversationId);
    if (conversation != null && conversation.unread > 0) {
      _reportRead();
    }
  }

  @override
  void dispose() {
    _recTimer?.cancel();
    unawaited(_voice.dispose());
    final im = context.read<ImClient>();
    if (im.activeConversationId == widget.conversationId) {
      im.activeConversationId = null;
    }
    context.read<ChatStore>().removeListener(_onStoreChanged);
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

  // ---------------------------------------------------------------- 搜索定位

  /// 每条气泡的 key，用来把搜索命中的那条滚进视野。
  final Map<String, GlobalKey> _bubbleKeys = {};

  String _keyOfMessage(Message message) =>
      message.msgId.isNotEmpty ? message.msgId : message.id;

  GlobalKey _keyFor(Message message) =>
      _bubbleKeys.putIfAbsent(_keyOfMessage(message), () => GlobalKey());

  /// 从全局搜索进来：逐轮逼近目标消息，再滚到视野中间并短暂高亮。
  void _focusOn(String msgId) {
    final messages = context.read<ChatStore>().messagesOf(widget.conversationId);
    final targetIndex = messages.indexWhere((m) => m.msgId == msgId);
    if (targetIndex < 0) {
      _jumpToBottom();
      return;
    }
    setState(() => _highlightId = msgId);

    var tries = 0;
    void clearHighlight() {
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) setState(() => _highlightId = null);
      });
    }

    void settle() {
      if (!mounted) return;
      if (!_scroll.hasClients) {
        if (tries++ < 8) {
          Future.delayed(const Duration(milliseconds: 80), settle);
        }
        return;
      }

      final targetContext = _bubbleKeys[msgId]?.currentContext;
      if (targetContext != null) {
        Scrollable.ensureVisible(
          targetContext,
          alignment: 0.35,
          duration: const Duration(milliseconds: 220),
        );
        clearHighlight();
        return;
      }

      if (tries++ >= 8) {
        clearHighlight();
        return;
      }

      // 找一条已经建出来的气泡，判断该往上还是往下走。
      int? nearIndex;
      for (var i = 0; i < messages.length; i++) {
        final ctx = _bubbleKeys[_keyOfMessage(messages[i])]?.currentContext;
        if (ctx == null) continue;
        if (nearIndex == null ||
            (i - targetIndex).abs() < (nearIndex - targetIndex).abs()) {
          nearIndex = i;
        }
      }

      final maxExtent = _scroll.position.maxScrollExtent;
      final average = messages.isEmpty ? 0.0 : maxExtent / messages.length;
      final double next;
      if (nearIndex == null) {
        next = maxExtent * targetIndex / (messages.length - 1).clamp(1, 1 << 30);
      } else {
        var delta = (targetIndex - nearIndex) * average;
        if (delta.abs() < average) delta = targetIndex > nearIndex ? average : -average;
        next = _scroll.offset + delta;
      }
      _scroll.jumpTo(next.clamp(0.0, maxExtent));
      Future.delayed(const Duration(milliseconds: 70), settle);
    }

    Future.delayed(const Duration(milliseconds: 150), settle);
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

  Future<void> _toggleRecord() async {
    if (_recording) {
      await _finishRecord();
      return;
    }
    try {
      await _voice.start();
    } catch (e) {
      _toast('$e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _recording = true;
      _recSeconds = 0;
    });
    _recTimer?.cancel();
    _recTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _recSeconds += 1);
      if (_recSeconds >= 600) unawaited(_finishRecord());
    });
  }

  Future<void> _cancelRecord() async {
    _recTimer?.cancel();
    await _voice.cancel();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _recSeconds = 0;
    });
  }

  Future<void> _finishRecord() async {
    _recTimer?.cancel();
    final clip = await _voice.stop();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _recSeconds = 0;
    });
    if (clip == null) {
      _toast('这段太短了，多说一句');
      return;
    }
    try {
      await context.read<Outbox>().sendAttachment(
            widget.conversationId,
            path: clip.path,
            fileName: '语音 ${clip.seconds}s.ogg',
            mime: 'audio/ogg',
            durationMs: clip.durationMs,
          );
    } on OctProtocolException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('语音没发出去：$e');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  Future<void> _toggleVoice(Message message) async {
    final key = message.msgId.isEmpty ? message.id : message.msgId;
    if (VoicePlay.instance.playing.value == key) {
      await VoicePlay.instance.stop();
      return;
    }
    final path = await _ensureLocal(message);
    if (path == null) {
      _toast('语音还没下载好，稍等一下再点');
      return;
    }
    try {
      await VoicePlay.instance.toggle(key, path, hintMs: message.durationMs);
    } catch (e) {
      _toast('$e');
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final outbox = context.read<Outbox>();
    final reply = _replyTarget;
    _input.clear();
    setState(() => _replyTarget = null);
    try {
      await outbox.sendText(
        widget.conversationId,
        text,
        replyTo: reply == null ? null : reply.msgId,
        replyName: reply == null ? null : _senderNameOf(reply),
        replyExcerpt: reply == null ? null : _excerptOf(reply),
      );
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
    if (message.kind == MessageKind.audio) {
      await _toggleVoice(message);
      return;
    }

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

  // ---------------------------------------------------------------- 单条操作

  static const _recallWindow = Duration(minutes: 2);

  String _senderNameOf(Message message) {
    if (message.outgoing) {
      final name = context.read<ImClient>().selfName;
      return name.isEmpty ? '我' : name;
    }
    if (message.senderName != null && message.senderName!.isNotEmpty) {
      return message.senderName!;
    }
    final conversation =
        context.read<ChatStore>().conversationOf(widget.conversationId);
    return conversation == null
        ? '对方'
        : context.read<ChatStore>().titleOf(conversation);
  }

  String _excerptOf(Message message) => switch (message.kind) {
        MessageKind.text => TextControl.excerptOf(message.content),
        MessageKind.image => '[图片]',
        MessageKind.video => '[视频]',
        MessageKind.file => '[文件] ${message.fileName ?? ''}'.trim(),
        MessageKind.audio => '[语音] ${message.fileName ?? ''}'.trim(),
      };

  bool _canRecall(Message message) {
    if (!message.outgoing || message.recalled || message.msgId.isEmpty) {
      return false;
    }
    if (message.state != DeliveryState.sent) return true; // 还没真正发出去
    final age = DateTime.now().difference(message.time);
    return age <= _recallWindow;
  }

  Future<void> _showMessageMenu(Message message) async {
    if (message.recalled) return;
    final p = context.tg;
    final isText = message.kind == MessageKind.text;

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
            if (isText)
              _menuItem(sheetContext, Icons.reply, '回复', 'reply'),
            if (isText)
              _menuItem(sheetContext, Icons.copy, '复制', 'copy'),
            _menuItem(sheetContext, Icons.forward, '转发', 'forward'),
            _menuItem(sheetContext, Icons.bookmark_border, '收藏', 'favorite'),
            if (!isText)
              _menuItem(sheetContext, Icons.download_outlined, '保存', 'save'),
            if (_canRecall(message))
              _menuItem(
                sheetContext,
                message.state == DeliveryState.sent
                    ? Icons.undo
                    : Icons.cancel_outlined,
                message.state == DeliveryState.sent ? '撤回' : '取消发送',
                'recall',
                danger: message.state == DeliveryState.sent,
              ),
            _menuItem(sheetContext, Icons.checklist, '多选', 'select'),
            _menuItem(
              sheetContext,
              Icons.delete_outline,
              '删除',
              'delete',
              danger: true,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    switch (action) {
      case 'reply':
        setState(() => _replyTarget = message);
        break;
      case 'copy':
        await copyText(context, message.content);
        break;
      case 'forward':
        await _forwardMessages([message]);
        break;
      case 'favorite':
        await _favoriteMessages([message]);
        break;
      case 'save':
        await _saveMessages([message]);
        break;
      case 'recall':
        await _recall(message);
        break;
      case 'select':
        _enterSelect(message);
        break;
      case 'delete':
        await _deleteMessages([message]);
        break;
    }
  }

  Widget _menuItem(
    BuildContext sheetContext,
    IconData icon,
    String title,
    String action, {
    bool danger = false,
  }) {
    final p = sheetContext.tg;
    final color = danger ? p.danger : p.primaryText;
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 20, color: danger ? p.danger : p.accent),
      title: Text(title, style: TextStyle(color: color, fontSize: 15)),
      onTap: () => Navigator.of(sheetContext).pop(action),
    );
  }

  Future<void> _recall(Message message) async {
    final outbox = context.read<Outbox>();
    final store = context.read<ChatStore>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('撤回消息'),
        content: const Text('撤回后对方会看到“撤回了一条消息”，内容不再显示。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('撤回'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // 还没发出去：直接从队列里丢掉，对方什么都没收到。
    if (outbox.itemOf(message.msgId) != null) {
      await outbox.drop(message.msgId);
      return;
    }

    try {
      // 原生 msg.delete；老服务端会回「不认识的操作」，Outbox 里自动回退文本约定。
      await outbox.recall(widget.conversationId, message.msgId);
      store.recallMessage(widget.conversationId, message.msgId);
    } on OctProtocolException catch (e) {
      _toast('撤回失败：${e.message}');
    } catch (e) {
      _toast('撤回失败：$e');
    }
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
    final messages = _selectedMessages(context.read<ChatStore>());
    await _forwardMessages(messages);
  }

  Future<void> _forwardMessages(List<Message> messages) async {
    if (messages.isEmpty) return;
    final store = context.read<ChatStore>();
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
        lines.add('${_senderNameOf(message)}：${_plainText(message)}');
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
    await _favoriteMessages(_selectedMessages(context.read<ChatStore>()));
  }

  Future<void> _favoriteMessages(List<Message> messages) async {
    if (messages.isEmpty) return;
    final store = context.read<ChatStore>();
    final favorites = context.read<FavoritesStore>();
    final conversation = store.conversationOf(widget.conversationId);
    final title = conversation == null ? '聊天' : store.titleOf(conversation);

    var added = 0;
    for (final message in messages) {
      final ok = await favorites.add(
        message: message,
        conversationId: widget.conversationId,
        conversationTitle: title,
        sender: _senderNameOf(message),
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
    await _saveMessages(_selectedMessages(context.read<ChatStore>()));
  }

  Future<void> _saveMessages(List<Message> messages) async {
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
    await _deleteMessages(_selectedMessages(context.read<ChatStore>()));
  }

  Future<void> _deleteMessages(List<Message> messages) async {
    if (messages.isEmpty) return;
    final store = context.read<ChatStore>();
    final outbox = context.read<Outbox>();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除消息'),
        content: Text(
          messages.length == 1
              ? '在本机删除这条消息？对方那边不受影响。'
              : '在本机删除选中的 ${messages.length} 条消息？对方那边不受影响。',
        ),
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
      MessageKind.audio => '[语音] ${message.fileName ?? ''}'.trim(),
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
    // 单会话背景优先，没单独设才用全局背景。
    final own = settings.convWallpaper(widget.conversationId);
    final path = own.isNotEmpty ? own : settings.chatWallpaper;
    if (path.isEmpty) return const SizedBox.shrink();
    final p = context.tg;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(
          File(path),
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
            uid: contact?.uid,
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
    final store = context.read<ChatStore>();
    final conversation = store.conversationOf(widget.conversationId);
    final groupChat = conversation?.isGroup ?? false;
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
        key: _keyFor(message),
        message: message,
        selected: _selecting && _selected.contains(key),
        selecting: _selecting,
        highlight: _highlightId != null && _highlightId == message.msgId,
        showSender: groupChat && !message.outgoing,
        senderName: message.senderName,
        readByPeer: message.outgoing &&
            conversation != null &&
            store.isReadByOthers(conversation, message),
        onTap: () {
          if (_selecting) {
            _toggleSelect(message);
          } else {
            _openMessage(message);
          }
        },
        onLongPress: () => _showMessageMenu(message),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyTarget != null) _replyBanner(context, _replyTarget!),
            if (_recording) _recordingBar(context),
            if (!_recording)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                onPressed: _pickAttach,
                icon: Icon(Icons.attach_file, color: p.secondaryText),
                tooltip: '发送图片 / 视频 / 文件',
              ),
              IconButton(
                onPressed: _toggleRecord,
                icon: Icon(Icons.mic_none, color: p.secondaryText),
                tooltip: '录一条语音',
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
          ],
        ),
      ),
    );
  }

  /// 输入框上方的「正在回复 xxx」条。
  Widget _recordingBar(BuildContext context) {
    final p = context.tg;
    final mm = (_recSeconds ~/ 60).toString().padLeft(2, '0');
    final ss = (_recSeconds % 60).toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: _cancelRecord,
            icon: Icon(Icons.delete_outline, color: p.secondaryText),
            tooltip: '取消',
          ),
          Expanded(
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: p.searchField,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Icon(Icons.fiber_manual_record, size: 12, color: p.danger),
                  const SizedBox(width: 8),
                  Text('录音中 $mm:$ss',
                      style: TextStyle(color: p.primaryText, fontSize: 14)),
                  const Spacer(),
                  Text('最长 10 分钟',
                      style: TextStyle(color: p.secondaryText, fontSize: 11)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _finishRecord,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
              child: const Icon(Icons.arrow_upward, size: 20, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _replyBanner(BuildContext context, Message target) {
    final p = context.tg;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 8, 0),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 3, color: p.accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '回复 ${_senderNameOf(target)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _excerptOf(target),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.secondaryText, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, size: 18, color: p.secondaryText),
                onPressed: () => setState(() => _replyTarget = null),
                tooltip: '取消回复',
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 只给当前会话换背景，其他会话不受影响。
  Future<void> _pickConvWallpaper(BuildContext context) async {
    final settings = context.read<SettingsController>();
    final id = widget.conversationId;
    final hasOwn = settings.hasConvWallpaper(id);
    final action = await showModalBottomSheet<String>(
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
              leading: Icon(Icons.image_outlined,
                  color: sheetContext.tg.accent),
              title: Text(
                hasOwn ? '换一张背景' : '给这个会话单独设背景',
                style: TextStyle(color: sheetContext.tg.primaryText),
              ),
              subtitle: Text(
                '只影响当前会话',
                style: TextStyle(color: sheetContext.tg.secondaryText),
              ),
              onTap: () => Navigator.of(sheetContext).pop('pick'),
            ),
            if (hasOwn)
              ListTile(
                leading:
                    Icon(Icons.restart_alt, color: sheetContext.tg.danger),
                title: Text(
                  '恢复默认背景',
                  style: TextStyle(color: sheetContext.tg.danger),
                ),
                onTap: () => Navigator.of(sheetContext).pop('clear'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    if (action == 'clear') {
      await settings.clearConvWallpaper(id);
      if (context.mounted) _toast('已恢复默认背景');
      return;
    }
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: false,
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;
    await settings.setConvWallpaper(id, path);
    if (context.mounted) _toast('这个会话的背景已更新');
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
              leading: Icon(Icons.image_outlined, color: sheetContext.tg.accent),
              title: Text(
                '聊天背景',
                style: TextStyle(color: sheetContext.tg.primaryText),
              ),
              onTap: () => Navigator.of(sheetContext).pop('wallpaper'),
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
    } else if (action == 'wallpaper') {
      await _pickConvWallpaper(context);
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
    super.key,
    required this.message,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    this.highlight = false,
    this.showSender = false,
    this.senderName,
    this.readByPeer = false,
  });

  final Message message;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// 对方（群聊里是所有其他成员）已经读到我这条。
  final bool readByPeer;

  /// 从搜索跳转过来时的短暂高亮。
  final bool highlight;

  /// 群聊里显示发送者昵称。
  final bool showSender;
  final String? senderName;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final out = message.outgoing;
    final bg = out ? p.outBubble : p.inBubble;
    final fg = out ? p.outBubbleText : p.inBubbleText;
    final timeColor = out ? p.outTime : p.inTime;

    if (message.recalled) {
      return Align(
        alignment: out ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: onLongPress,
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              out ? '你撤回了一条消息' : '${senderName ?? '对方'}撤回了一条消息',
              style: TextStyle(
                color: p.secondaryText,
                fontSize: 12,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ),
      );
    }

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
            border: selected || highlight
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
              if (showSender && (senderName?.isNotEmpty ?? false)) ...[
                Text(
                  senderName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
              ],
              if (message.replyExcerpt != null) _quote(context, p, fg),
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
                    // 单勾＝已送到服务端，双勾＝对方已读。
                    Icon(
                      switch (message.state) {
                        DeliveryState.sending => Icons.schedule,
                        DeliveryState.queued => Icons.schedule,
                        DeliveryState.failed => Icons.error_outline,
                        DeliveryState.sent => readByPeer
                            ? Icons.done_all
                            : Icons.done,
                      },
                      size: 12,
                      color: message.state == DeliveryState.failed
                          ? p.danger
                          : (readByPeer ? p.accent : timeColor),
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

  /// 气泡里的引用块：谁 + 原文摘要。
  Widget _quote(BuildContext context, TgPalette p, Color fg) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 200,
        margin: const EdgeInsets.only(bottom: 5),
        color: (p.isDark ? Colors.white : Colors.black).withValues(alpha: 0.07),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 2.5, color: p.accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(7, 4, 7, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        message.replyName ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        message.replyExcerpt ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fg.withValues(alpha: 0.85),
                          fontSize: 12.5,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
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

      case MessageKind.audio:
        return _voiceTile(context, fg);
    }
  }

  Widget _voiceTile(BuildContext context, Color fg) {
    final p = context.tg;
    final key = message.msgId.isEmpty ? message.id : message.msgId;
    final seconds = _voiceSecondsOf(message);
    return ValueListenableBuilder<String?>(
      valueListenable: VoicePlay.instance.playing,
      builder: (context, playing, _) {
        final mine = playing == key;
        final tile = Container(
          constraints: const BoxConstraints(minWidth: 132),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          color: Colors.transparent,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                mine ? Icons.stop_circle_rounded : Icons.play_circle_fill_rounded,
                size: 30,
                color: p.accent,
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '语音 $seconds″',
                    style: TextStyle(
                        color: fg, fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    mine ? '正在播放' : '点击播放',
                    style: TextStyle(color: p.secondaryText, fontSize: 11),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              // 倍速：1× → 1.5× → 3×，点一下换档，正在放也立刻生效。
              ValueListenableBuilder<double>(
                valueListenable: VoicePlay.instance.rate,
                builder: (context, rate, _) => InkWell(
                  onTap: () => VoicePlay.instance.cycleRate(),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      VoicePlay.labelOf(rate),
                      style: TextStyle(
                          color: p.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 播放时在气泡上方浮出进度条：可拖动定位，点停止后收起。
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: mine
                  ? _VoiceScrubber(
                      hintSeconds: seconds,
                      onStop: () => VoicePlay.instance.stop(),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            tile,
          ],
        );
      },
    );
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

int _voiceSecondsOf(Message message) {
  // 发送端录制时就带上了真实毫秒数，两端都读它，保证同一个数字。
  if (message.durationMs > 0) {
    return (message.durationMs / 1000).round().clamp(1, 600);
  }
  final name = message.fileName ?? '';
  final match = RegExp(r'(\d+)\s*[sS秒]', caseSensitive: false).firstMatch(name);
  final parsed = int.tryParse(match?.group(1) ?? '');
  if (parsed != null && parsed > 0) return parsed;
  // 64 kbps OGG ≈ 8 KB/秒。
  final bytes = (message.fileSize ?? 0) - 44;
  if (bytes <= 0) return 0;
  return (bytes / 8000).ceil();
}

/// 播放语音时浮在气泡上方的进度条：可拖动定位，右侧停止。
class _VoiceScrubber extends StatelessWidget {
  final int hintSeconds;
  final Future<void> Function() onStop;

  const _VoiceScrubber({required this.hintSeconds, required this.onStop});

  static String _fmt(Duration value) {
    final seconds = value.inSeconds.clamp(0, 3599);
    final mm = (seconds ~/ 60).toString().padLeft(2, '0');
    final ss = (seconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 0, 2, 0),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.accent.withValues(alpha: 0.3)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ValueListenableBuilder<Duration>(
        valueListenable: VoicePlay.instance.total,
        builder: (context, total, _) {
          final hint = Duration(seconds: hintSeconds);
          final span = total > hint ? total : hint;
          final maxMs = span.inMilliseconds <= 0 ? 1000 : span.inMilliseconds;
          return ValueListenableBuilder<Duration?>(
            valueListenable: VoicePlay.instance.scrub,
            builder: (context, scrub, _) => ValueListenableBuilder<Duration>(
              valueListenable: VoicePlay.instance.position,
              builder: (context, pos, _) {
                final shown = scrub ?? pos;
                final value = shown.inMilliseconds.clamp(0, maxMs).toDouble();
                return Row(
                  children: [
                    Text(
                      _fmt(shown),
                      style: TextStyle(fontSize: 10, color: p.secondaryText),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6),
                          overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12),
                          activeTrackColor: p.accent,
                          inactiveTrackColor: p.accent.withValues(alpha: 0.22),
                        ),
                        child: Slider(
                          min: 0,
                          max: maxMs.toDouble(),
                          value: value,
                          onChanged: (next) => VoicePlay.instance
                              .previewSeek(Duration(milliseconds: next.round())),
                          onChangeEnd: (_) => VoicePlay.instance.commitSeek(),
                        ),
                      ),
                    ),
                    Text(
                      _fmt(span),
                      style: TextStyle(fontSize: 10, color: p.secondaryText),
                    ),
                    IconButton(
                      tooltip: '停止播放',
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      onPressed: onStop,
                      icon: Icon(Icons.stop_rounded, color: p.accent),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}
