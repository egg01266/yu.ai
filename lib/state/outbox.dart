import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/media/media_store.dart';
import '../core/net/frames.dart';
import '../core/net/text_control.dart';
import '../core/storage/app_database.dart';
import '../models/message.dart';
import 'chat_store.dart';
import 'im_client.dart';

/// 一条待发消息的状态。
enum OutboxStatus { pending, sending, failed }

/// 待发送队列里的一项。
///
/// 它和界面无关：消息一按发送就进了这里，聊天页只是顺带看一眼进度；
/// 退出聊天框、把应用切到后台、甚至进程被杀之后重开，都会接着发。
class OutboxItem {
  final String msgId;
  final String conversationId;
  final MessageKind kind;

  /// 文本消息的正文。
  final String text;

  /// 引用回复的原生字段（0.26.5）；老服务端会在发送层回退成文本约定。
  final String? replyTo;
  final String? replyName;
  final String? replyExcerpt;

  /// 附件在本机的路径。
  final String? path;
  final String? fileName;
  final String? mime;
  final int fileSize;

  /// 语音时长（毫秒），随 file.request 上送。
  final int durationMs;

  final int createdAtMs;

  OutboxStatus status;
  int attempts;
  String? error;

  OutboxItem({
    required this.msgId,
    required this.conversationId,
    required this.kind,
    this.text = '',
    this.replyTo,
    this.replyName,
    this.replyExcerpt,
    this.path,
    this.fileName,
    this.mime,
    this.fileSize = 0,
    this.durationMs = 0,
    required this.createdAtMs,
    this.status = OutboxStatus.pending,
    this.attempts = 0,
    this.error,
  });

  bool get isText => kind == MessageKind.text;

  bool get hasReply =>
      (replyExcerpt ?? '').trim().isNotEmpty || (replyTo ?? '').trim().isNotEmpty;

  Map<String, dynamic> toMap() => {
        'msgId': msgId,
        'conversationId': conversationId,
        'kind': kind.name,
        'text': text,
        'replyTo': replyTo,
        'replyName': replyName,
        'replyExcerpt': replyExcerpt,
        'path': path,
        'fileName': fileName,
        'mime': mime,
        'fileSize': fileSize,
        'durationMs': durationMs,
        'createdAtMs': createdAtMs,
      };

  factory OutboxItem.fromMap(Map<String, dynamic> m) => OutboxItem(
        msgId: (m['msgId'] as String?) ?? '',
        conversationId: (m['conversationId'] as String?) ?? '',
        kind: MessageKind.values.firstWhere(
          (k) => k.name == m['kind'],
          orElse: () => MessageKind.text,
        ),
        text: (m['text'] as String?) ?? '',
        replyTo: m['replyTo'] as String?,
        replyName: m['replyName'] as String?,
        replyExcerpt: m['replyExcerpt'] as String?,
        path: m['path'] as String?,
        fileName: m['fileName'] as String?,
        mime: m['mime'] as String?,
        fileSize: (m['fileSize'] as num?)?.toInt() ?? 0,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        createdAtMs: (m['createdAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// 后台发送队列。
///
/// 单一 worker 顺序发送，失败按 5s / 15s / 30s / 60s 退避重试；
/// 断线时不消耗重试次数，重连成功会立刻把积压的重新推一遍。
class Outbox extends ChangeNotifier {
  Outbox({required this.im, required this.store}) {
    im.addListener(_onImChanged);
  }

  final ImClient im;
  final ChatStore store;

  final Map<String, OutboxItem> _items = {};
  final Map<String, Timer> _timers = {};

  bool _busy = false;
  bool _disposed = false;

  /// 还有多少条在排队 / 发送中（失败的不算）。
  int get pendingCount =>
      _items.values.where((i) => i.status != OutboxStatus.failed).length;

  bool get hasPending => _items.isNotEmpty;

  List<OutboxItem> get items {
    final list = _items.values.toList()
      ..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
    return List<OutboxItem>.unmodifiable(list);
  }

  OutboxItem? itemOf(String msgId) => _items[msgId];

  List<OutboxItem> itemsOf(String conversationId) => _items.values
      .where((i) => i.conversationId == conversationId)
      .toList(growable: false);

  // ---------------------------------------------------------------- 入队

  /// 发送文本：立刻落一条本地消息并返回，网络发送交给 worker。
  ///
  /// [replyTo]/[replyName]/[replyExcerpt] 是原生引用字段（0.26.5）；
  /// 老服务端不认识这几个字段时会忽略，也不会报错。
  Future<void> sendText(
    String conversationId,
    String text, {
    String? replyTo,
    String? replyName,
    String? replyExcerpt,
  }) async {
    final error = validateText(text);
    if (error != null) throw OctProtocolException(error);

    final conversation = store.conversationOf(conversationId);
    if (conversation == null) throw OctProtocolException('会话不存在');

    final content = text.trim();
    if (content.isEmpty) return;
    if (conversation.isGroup && content.runes.length > OctLimits.maxTextRunes) {
      throw OctProtocolException('消息太长');
    }

    final quoteName = replyName?.trim() ?? '';
    final quoteText = replyExcerpt?.trim() ?? '';
    final quoteId = replyTo?.trim() ?? '';

    final msgId = OctFrames.newMsgId();
    final now = DateTime.now().millisecondsSinceEpoch;

    store.addMessage(
      conversationId,
      Message(
        id: msgId,
        msgId: msgId,
        outgoing: true,
        kind: MessageKind.text,
        content: content,
        timestampMs: now,
        state: DeliveryState.queued,
        seq: now,
        replyName: quoteName.isEmpty ? null : quoteName,
        replyExcerpt: quoteText.isEmpty ? null : quoteText,
      ),
      preview: content,
    );

    final item = OutboxItem(
      msgId: msgId,
      conversationId: conversationId,
      kind: MessageKind.text,
      text: content,
      replyTo: quoteId.isEmpty ? null : quoteId,
      replyName: quoteName.isEmpty ? null : quoteName,
      replyExcerpt: quoteText.isEmpty ? null : quoteText,
      createdAtMs: now,
    );
    await _enqueue(item);
  }

  /// 发一条不出现在会话里的控制文本（老服务端撤回回退用）。
  ///
  /// 控制消息不进本地消息表，所以断线重试、重连复活走的是同一套队列。
  Future<void> sendControl(String conversationId, String text) async {
    if (store.conversationOf(conversationId) == null) {
      throw OctProtocolException('会话不存在');
    }
    final msgId = OctFrames.newMsgId();
    await _enqueue(OutboxItem(
      msgId: msgId,
      conversationId: conversationId,
      kind: MessageKind.text,
      text: text,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  /// 撤回一条已发出的消息。
  ///
  /// 优先走原生 `msg.delete`（服务端裁决 2 分钟窗口并广播）；
  /// 服务端回「不认识的操作」说明它还是 0.26.3/0.26.4，回退到文本约定。
  /// 撤回有时效，所以不走发送队列：离线时直接失败，让用户看到原因。
  Future<void> recall(String conversationId, String msgId) async {
    if (!im.online) {
      throw OctProtocolException('未连接服务器，撤回需要在线');
    }
    try {
      await im.deleteMessage(conversationId: conversationId, msgId: msgId);
    } on OctProtocolException catch (e) {
      if (!e.message.contains('不认识的操作')) rethrow;
      await sendControl(conversationId, TextControl.recall(msgId));
    }
  }

  /// 发送刚选好的附件（已在应用目录里）。
  Future<void> sendPicked(String conversationId, PickedMedia media) =>
      sendAttachment(
        conversationId,
        path: media.path,
        fileName: media.name,
        mime: media.mime,
        size: media.size,
      );

  /// 发送一个本机文件；转发历史附件也走这里。
  Future<void> sendAttachment(
    String conversationId, {
    required String path,
    required String fileName,
    required String mime,
    int size = 0,
    int durationMs = 0,
  }) async {
    final conversation = store.conversationOf(conversationId);
    if (conversation == null) throw OctProtocolException('会话不存在');

    final file = File(path);
    if (!await file.exists()) throw OctProtocolException('文件不存在');
    final length = size > 0 ? size : await file.length();
    if (length <= 0 || length > OctLimits.maxFileBytes) {
      throw OctProtocolException('文件大小超出上限（64 MB）');
    }

    final lower = mime.toLowerCase();
    final kind = lower.startsWith('image/')
        ? MessageKind.image
        : lower.startsWith('video/')
            ? MessageKind.video
            : (lower.contains('ogg') ||
                    lower.contains('m4a') ||
                    lower.contains('mp4') ||
                    lower.startsWith('audio/'))
                ? MessageKind.audio
                : MessageKind.file;

    final msgId = OctFrames.newMsgId();
    final now = DateTime.now().millisecondsSinceEpoch;

    store.addMessage(
      conversationId,
      Message(
        id: msgId,
        msgId: msgId,
        outgoing: true,
        kind: kind,
        content: path,
        timestampMs: now,
        state: DeliveryState.queued,
        seq: now,
        fileName: fileName,
        fileSize: length,
        mime: mime,
        durationMs: durationMs,
      ),
      preview: switch (kind) {
        MessageKind.image => '[图片]',
        MessageKind.video => '[视频]',
        MessageKind.file => '[文件] $fileName',
        MessageKind.audio => '[语音]',
        MessageKind.text => '',
      },
    );

    final item = OutboxItem(
      msgId: msgId,
      conversationId: conversationId,
      kind: kind,
      path: path,
      fileName: fileName,
      mime: mime,
      fileSize: length,
      durationMs: durationMs,
      createdAtMs: now,
    );
    await _enqueue(item);
  }

  Future<void> _enqueue(OutboxItem item) async {
    _items[item.msgId] = item;
    await _persist(item);
    notifyListeners();
    unawaited(_pump());
  }

  // ---------------------------------------------------------------- 重试

  /// 手动重发一条失败的消息。
  void retry(String msgId) {
    final item = _items[msgId];
    if (item == null) return;
    _timers.remove(msgId)?.cancel();
    item
      ..status = OutboxStatus.pending
      ..attempts = 0
      ..error = null;
    store.setMessageState(item.conversationId, item.msgId, DeliveryState.queued);
    unawaited(_persist(item));
    notifyListeners();
    unawaited(_pump());
  }

  /// 丢掉一条（用户主动取消发送）。
  Future<void> drop(String msgId) async {
    final item = _items.remove(msgId);
    _timers.remove(msgId)?.cancel();
    await AppDatabase.instance.outbox.delete(msgId);
    if (item != null) {
      store.deleteMessages(item.conversationId, {item.msgId});
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- 恢复

  /// 换账号：上一位的待发队列全部丢掉，重新读当前账号的分区。
  Future<void> reload() async {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _items.clear();
    notifyListeners();
    await restore();
  }

  /// 启动时把上次没发完的重新排上（杀进程也不丢）。
  Future<void> restore() async {
    final box = AppDatabase.instance.outbox;
    for (final key in box.keys.toList()) {
      final raw = box.get(key);
      if (raw is! Map) {
        await box.delete(key);
        continue;
      }
      final item = OutboxItem.fromMap(raw.cast<String, dynamic>());
      if (item.msgId.isEmpty || item.conversationId.isEmpty) {
        await box.delete(key);
        continue;
      }
      final message = store.messageOf(item.conversationId, item.msgId);
      if (message == null || message.state == DeliveryState.sent) {
        await box.delete(key);
        continue;
      }
      if (!item.isText) {
        final path = item.path;
        if (path == null || !File(path).existsSync()) {
          await box.delete(key);
          store.setMessageState(
            item.conversationId,
            item.msgId,
            DeliveryState.failed,
          );
          continue;
        }
      }
      _items[item.msgId] = item
        ..status = OutboxStatus.pending
        ..error = null;
      store.setMessageState(
        item.conversationId,
        item.msgId,
        DeliveryState.queued,
      );
    }
    if (_items.isNotEmpty) {
      notifyListeners();
      unawaited(_pump());
    }
  }

  // ---------------------------------------------------------------- worker

  void _onImChanged() {
    if (!im.online || _items.isEmpty) return;
    var revived = false;
    for (final item in _items.values) {
      if (item.status == OutboxStatus.failed) {
        item
          ..status = OutboxStatus.pending
          ..attempts = 0
          ..error = null;
        store.setMessageState(
          item.conversationId,
          item.msgId,
          DeliveryState.queued,
        );
        revived = true;
      }
    }
    if (revived) {
      notifyListeners();
      unawaited(_pump());
    }
  }

  Future<void> _pump() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      while (!_disposed) {
        OutboxItem? next;
        for (final item in _items.values) {
          if (item.status == OutboxStatus.pending) {
            if (next == null || item.createdAtMs < next.createdAtMs) next = item;
          }
        }
        if (next == null) break;
        final ok = await _deliver(next);
        if (!ok) break;
      }
    } finally {
      _busy = false;
    }
  }

  Future<bool> _deliver(OutboxItem item) async {
    if (!im.online) {
      _markFailed(item, '未连接服务器，联网后会自动重发', scheduleRetry: false);
      return false;
    }

    item
      ..status = OutboxStatus.sending
      ..error = null;
    store.setMessageState(
      item.conversationId,
      item.msgId,
      DeliveryState.sending,
    );
    notifyListeners();

    try {
      if (item.isText) {
        await im.deliverText(
          conversationId: item.conversationId,
          msgId: item.msgId,
          text: item.text,
          seq: item.createdAtMs,
          replyTo: item.replyTo,
          replyName: item.replyName,
          replyExcerpt: item.replyExcerpt,
        );
      } else {
        final path = item.path;
        if (path == null) throw OctProtocolException('附件路径丢失');
        await im.deliverFile(
          conversationId: item.conversationId,
          msgId: item.msgId,
          file: File(path),
          fileName: item.fileName ?? MediaStore.nameOf(path),
          mime: item.mime ?? 'application/octet-stream',
          durationMs: item.durationMs,
          onProgress: (sent, total) {
            if (total > 0) {
              store.setMessageProgress(
                item.conversationId,
                item.msgId,
                sent / total,
              );
            }
          },
        );
      }
      _items.remove(item.msgId);
      await AppDatabase.instance.outbox.delete(item.msgId);
      store.setMessageProgress(item.conversationId, item.msgId, 0);
      notifyListeners();
      return true;
    } on OctProtocolException catch (e) {
      _markFailed(item, e.message);
      return false;
    } catch (e) {
      _markFailed(item, '发送失败：$e');
      return false;
    }
  }

  void _markFailed(
    OutboxItem item,
    String message, {
    bool scheduleRetry = true,
  }) {
    item
      ..status = OutboxStatus.failed
      ..error = message
      ..attempts += 1;
    store.setMessageState(
      item.conversationId,
      item.msgId,
      DeliveryState.failed,
    );
    unawaited(_persist(item));
    notifyListeners();

    if (!scheduleRetry || _disposed) return;
    final delay = switch (item.attempts) {
      1 => const Duration(seconds: 5),
      2 => const Duration(seconds: 15),
      3 => const Duration(seconds: 30),
      4 => const Duration(seconds: 60),
      _ => null,
    };
    if (delay == null) return;
    _timers.remove(item.msgId)?.cancel();
    _timers[item.msgId] = Timer(delay, () {
      _timers.remove(item.msgId);
      final current = _items[item.msgId];
      if (current == null || current.status != OutboxStatus.failed) return;
      current.status = OutboxStatus.pending;
      store.setMessageState(
        current.conversationId,
        current.msgId,
        DeliveryState.queued,
      );
      notifyListeners();
      unawaited(_pump());
    });
  }

  Future<void> _persist(OutboxItem item) async {
    try {
      await AppDatabase.instance.outbox.put(item.msgId, item.toMap());
    } catch (e) {
      debugPrint('[outbox] 写入失败：$e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    im.removeListener(_onImChanged);
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}
