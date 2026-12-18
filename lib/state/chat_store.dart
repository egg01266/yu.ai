import 'package:flutter/foundation.dart';

import '../core/storage/app_database.dart';
import '../models/chat_group.dart';
import '../models/contact.dart';
import '../models/conversation.dart';
import '../models/message.dart';

/// 联系人 / 会话 / 群 / 消息的本地状态与持久化。
///
/// 所有写入都先落本地库（Hive），网络同步由 ImClient 负责调用这里的方法，
/// 因此断网重开也还能看到历史。
class ChatStore extends ChangeNotifier {
  final Map<String, Contact> _contacts = {};
  final Map<String, Conversation> _conversations = {};
  final Map<String, List<Message>> _messages = {};
  final Map<String, ChatGroup> _groups = {};

  bool _ready = false;
  bool get ready => _ready;

  /// 自己的 uid，用于把「我发的」和「别人发的」区分开。
  String selfUid = '';

  // ---------------------------------------------------------------- 加载

  Future<void> load() async {
    final db = AppDatabase.instance;

    for (final key in db.contacts.keys) {
      final raw = db.contacts.get(key);
      if (raw is Map) {
        final c = Contact.fromMap(raw.cast<String, dynamic>());
        _contacts[c.uid] = c;
      }
    }

    for (final key in db.groups.keys) {
      final raw = db.groups.get(key);
      if (raw is Map) {
        final g = ChatGroup.fromMap(raw.cast<String, dynamic>());
        _groups[g.id] = g;
      }
    }

    for (final key in db.conversations.keys) {
      final raw = db.conversations.get(key);
      if (raw is Map) {
        final c = Conversation.fromMap(raw.cast<String, dynamic>());
        _conversations[c.id] = c;
      }
    }

    for (final key in db.messages.keys) {
      final raw = db.messages.get(key);
      final list = <Message>[];
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) {
            list.add(Message.fromMap(item.cast<String, dynamic>()));
          }
        }
      }
      _messages[key.toString()] = list;
    }

    _ready = true;
    notifyListeners();
  }

  // ---------------------------------------------------------------- 查询

  List<Conversation> get conversations {
    final list = _conversations.values
        .where((c) => c.isGroup || _messages[c.id] != null)
        .toList()
      ..sort((a, b) => b.lastTimestampMs.compareTo(a.lastTimestampMs));
    return list;
  }

  /// 好友优先，其次按昵称排序。
  List<Contact> get contacts {
    final list = _contacts.values
        .where((c) => c.uid != selfUid)
        .toList()
      ..sort((a, b) {
        if (a.isFriend != b.isFriend) return a.isFriend ? -1 : 1;
        return a.displayName.compareTo(b.displayName);
      });
    return list;
  }

  List<Contact> get friends =>
      contacts.where((c) => c.isFriend).toList(growable: false);

  Contact? contactOf(String uid) => _contacts[uid];

  ChatGroup? groupOf(String gid) => _groups[gid];

  List<ChatGroup> get groups {
    final list = _groups.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  Conversation? conversationOf(String id) => _conversations[id];

  List<Message> messagesOf(String conversationId) {
    final list = _messages[conversationId];
    if (list == null) return const [];
    return List<Message>.unmodifiable(list);
  }

  int get totalUnread =>
      _conversations.values.fold(0, (sum, c) => sum + c.unread);

  /// 历史同步游标：本机所有会话里最大的消息时间。
  int get maxSyncedMs {
    var max = 0;
    for (final c in _conversations.values) {
      if (c.lastTimestampMs > max) max = c.lastTimestampMs;
    }
    return max;
  }

  String titleOf(Conversation c) {
    if (c.isGroup) {
      final group = _groups[c.groupId];
      return group?.name ?? (c.groupName.isEmpty ? c.groupId : c.groupName);
    }
    final contact = _contacts[c.peerUid];
    return contact?.displayName ?? c.peerUid;
  }

  // ---------------------------------------------------------------- 联系人

  Contact ensureContact(
    String uid, {
    String? name,
    bool? isFriend,
    bool? privacy,
    String? note,
  }) {
    final existing = _contacts[uid];
    if (existing == null) {
      final contact = Contact(
        uid: uid,
        name: (name == null || name.isEmpty) ? uid : name,
        isFriend: isFriend ?? false,
        privacy: privacy ?? false,
        note: note ?? '',
        seed: uid.hashCode.abs() % 997,
      );
      _contacts[uid] = contact;
      AppDatabase.instance.contacts.put(uid, contact.toMap());
      return contact;
    }
    var changed = false;
    if (name != null && name.isNotEmpty && name != existing.name) {
      existing.name = name;
      changed = true;
    }
    if (isFriend != null && isFriend != existing.isFriend) {
      existing.isFriend = isFriend;
      changed = true;
    }
    if (privacy != null && privacy != existing.privacy) {
      existing.privacy = privacy;
      changed = true;
    }
    if (note != null && note != existing.note) {
      existing.note = note;
      changed = true;
    }
    if (changed) {
      AppDatabase.instance.contacts.put(uid, existing.toMap());
    }
    return existing;
  }

  /// 好友列表变更：把不在列表里的普通联系人降级为陌生人。
  void applyFriends(List<String> friendUids) {
    final set = friendUids.toSet();
    // 好友可能还没上过线，先按 uid 建联系人，昵称等 presence 再补。
    for (final uid in set) {
      if (uid.isNotEmpty) ensureContact(uid, isFriend: true);
    }
    for (final contact in _contacts.values) {
      final shouldBeFriend = set.contains(contact.uid);
      if (contact.isFriend != shouldBeFriend) {
        contact.isFriend = shouldBeFriend;
        AppDatabase.instance.contacts.put(contact.uid, contact.toMap());
      }
    }
  }

  /// presence 名单：更新在线状态与昵称，顺便把没见过的人加进通讯录。
  void applyPresence(List<dynamic> users) {
    final online = <String>{};
    for (final raw in users) {
      if (raw is! Map) continue;
      final map = raw.cast<String, dynamic>();
      final uid = (map['uid'] as String?) ?? '';
      if (uid.isEmpty) continue;
      online.add(uid);
      ensureContact(
        uid,
        name: map['name'] as String?,
        privacy: map['privacy'] as bool?,
      );
    }
    for (final contact in _contacts.values) {
      contact.online = online.contains(contact.uid);
    }
    notifyListeners();
  }

  void setNote(String uid, String note) {
    final contact = _contacts[uid];
    if (contact == null) return;
    contact.note = note;
    AppDatabase.instance.contacts.put(uid, contact.toMap());
    notifyListeners();
  }

  // ---------------------------------------------------------------- 会话

  Conversation ensureDm(String uid) {
    final id = Conversation.dmId(uid);
    final existing = _conversations[id];
    if (existing != null) return existing;
    final conversation = Conversation(
      id: id,
      kind: ConversationKind.dm,
      peerUid: uid,
    );
    _conversations[id] = conversation;
    AppDatabase.instance.conversations.put(id, conversation.toMap());
    return conversation;
  }

  Conversation ensureGroup(ChatGroup group) {
    final id = Conversation.groupIdOf(group.id);
    final existing = _conversations[id];
    if (existing != null) {
      if (existing.groupName != group.name) {
        existing.groupName = group.name;
        AppDatabase.instance.conversations.put(id, existing.toMap());
      }
      return existing;
    }
    final conversation = Conversation(
      id: id,
      kind: ConversationKind.group,
      groupId: group.id,
      groupName: group.name,
    );
    _conversations[id] = conversation;
    AppDatabase.instance.conversations.put(id, conversation.toMap());
    return conversation;
  }

  void applyGroups(List<ChatGroup> groups) {
    for (final group in groups) {
      _groups[group.id] = group;
      AppDatabase.instance.groups.put(group.id, group.toMap());
      ensureGroup(group);
    }
    notifyListeners();
  }

  void applyGroupInfo(ChatGroup group) {
    _groups[group.id] = group;
    AppDatabase.instance.groups.put(group.id, group.toMap());
    ensureGroup(group);
    notifyListeners();
  }

  void markRead(String conversationId) {
    final conversation = _conversations[conversationId];
    if (conversation == null || conversation.unread == 0) return;
    conversation.unread = 0;
    AppDatabase.instance.conversations.put(
      conversationId,
      conversation.toMap(),
    );
    notifyListeners();
  }

  void clearHistory(String conversationId) {
    _messages[conversationId] = <Message>[];
    final conversation = _conversations[conversationId];
    if (conversation != null) {
      conversation
        ..lastPreview = ''
        ..lastTimestampMs = 0
        ..unread = 0;
      AppDatabase.instance.conversations.put(
        conversationId,
        conversation.toMap(),
      );
    }
    AppDatabase.instance.messages.put(conversationId, <dynamic>[]);
    notifyListeners();
  }

  void deleteConversation(String conversationId) {
    _conversations.remove(conversationId);
    _messages.remove(conversationId);
    AppDatabase.instance.conversations.delete(conversationId);
    AppDatabase.instance.messages.delete(conversationId);
    notifyListeners();
  }

  // ---------------------------------------------------------------- 消息

  /// 追加一条消息；同 `msg_id` 已存在时只更新状态，返回 false。
  bool addMessage(
    String conversationId,
    Message message, {
    String? preview,
    bool unread = false,
  }) {
    final list = _messages.putIfAbsent(conversationId, () => <Message>[]);

    if (message.msgId.isNotEmpty) {
      for (var i = 0; i < list.length; i++) {
        if (list[i].msgId == message.msgId) {
          list[i]
            ..state = message.state
            ..queued = message.queued
            ..timestampMs = message.timestampMs
            ..content = message.content.isEmpty
                ? list[i].content
                : message.content;
          _persistMessages(conversationId);
          notifyListeners();
          return false;
        }
      }
    }

    list.add(message);
    list.sort((a, b) => a.timestampMs.compareTo(b.timestampMs));

    final conversation = _conversations.putIfAbsent(
      conversationId,
      () => Conversation(
        id: conversationId,
        kind: conversationId.startsWith('group:')
            ? ConversationKind.group
            : ConversationKind.dm,
        peerUid: conversationId.startsWith('dm:')
            ? conversationId.substring(3)
            : '',
        groupId: conversationId.startsWith('group:')
            ? conversationId.substring(6)
            : '',
      ),
    );
    if (message.timestampMs >= conversation.lastTimestampMs) {
      conversation.lastTimestampMs = message.timestampMs;
      conversation.lastPreview = preview ?? _previewOf(message);
    }
    if (unread) conversation.unread += 1;

    _persistMessages(conversationId);
    AppDatabase.instance.conversations.put(
      conversationId,
      conversation.toMap(),
    );
    notifyListeners();
    return true;
  }

  /// 更新某条消息的发送状态（ack / 失败）。
  void setMessageState(
    String conversationId,
    String msgId,
    DeliveryState state, {
    bool queued = false,
    int? timestampMs,
  }) {
    final list = _messages[conversationId];
    if (list == null) return;
    for (final message in list) {
      if (message.msgId == msgId) {
        message
          ..state = state
          ..queued = queued;
        if (timestampMs != null) message.timestampMs = timestampMs;
        _persistMessages(conversationId);
        notifyListeners();
        return;
      }
    }
  }

  /// 上传成功后把服务端分配的 `file_id`、哈希与大小补到消息上。
  void attachUpload(
    String conversationId,
    String msgId, {
    required String fileId,
    required String sha256,
    required int size,
  }) {
    final list = _messages[conversationId];
    if (list == null) return;
    for (final message in list) {
      if (message.msgId == msgId) {
        message
          ..fileId = fileId
          ..sha256 = sha256
          ..fileSize = size;
        _persistMessages(conversationId);
        notifyListeners();
        return;
      }
    }
  }

  /// 文件下载完成后把本地路径写回消息。
  void setMessagePath(String conversationId, String msgId, String path) {
    final list = _messages[conversationId];
    if (list == null) return;
    for (final message in list) {
      if (message.msgId == msgId) {
        message.content = path;
        _persistMessages(conversationId);
        notifyListeners();
        return;
      }
    }
  }

  /// 上传 / 下载进度（只影响气泡上的百分比，不落库）。
  void setMessageProgress(String conversationId, String msgId, double value) {
    final list = _messages[conversationId];
    if (list == null) return;
    for (final message in list) {
      if (message.msgId == msgId) {
        message.progress = value.clamp(0, 1).toDouble();
        notifyListeners();
        return;
      }
    }
  }

  Message? messageOf(String conversationId, String msgId) {
    final list = _messages[conversationId];
    if (list == null) return null;
    for (final message in list) {
      if (message.msgId == msgId) return message;
    }
    return null;
  }

  /// 把一条消息标成「已撤回」：清空内容，只留占位行。
  ///
  /// 协议没有撤回帧，对端收到 `【撤回】msg_id` 控制文本后也走这里，
  /// 因此「我撤回」和「对方撤回」共用同一套本地状态。
  bool recallMessage(String conversationId, String msgId) {
    final list = _messages[conversationId];
    if (list == null || msgId.isEmpty) return false;
    for (final message in list) {
      if (message.msgId != msgId) continue;
      if (message.recalled) return true;
      message
        ..recalled = true
        ..content = ''
        ..fileName = null;

      final conversation = _conversations[conversationId];
      if (conversation != null &&
          message.timestampMs >= conversation.lastTimestampMs) {
        conversation.lastPreview =
            message.outgoing ? '你撤回了一条消息' : '撤回了一条消息';
        AppDatabase.instance.conversations.put(
          conversationId,
          conversation.toMap(),
        );
      }
      _persistMessages(conversationId);
      notifyListeners();
      return true;
    }
    return false;
  }

  // ---------------------------------------------------------------- 搜索

  /// 全文搜索本机消息（新的优先），只搜文本。
  List<MessageHit> searchMessages(String query, {int limit = 80}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final hits = <MessageHit>[];
    for (final entry in _messages.entries) {
      final conversation = _conversations[entry.key];
      if (conversation == null) continue;
      final list = entry.value;
      for (var i = list.length - 1; i >= 0; i--) {
        final message = list[i];
        if (message.recalled || message.kind != MessageKind.text) continue;
        if (!message.content.toLowerCase().contains(q)) continue;
        hits.add(MessageHit(
          conversation: conversation,
          message: message,
          title: titleOf(conversation),
        ));
        if (hits.length >= limit) {
          hits.sort((a, b) => b.message.timestampMs.compareTo(a.message.timestampMs));
          return hits;
        }
      }
    }
    hits.sort((a, b) => b.message.timestampMs.compareTo(a.message.timestampMs));
    return hits;
  }

  List<Contact> searchContacts(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return contacts
        .where((c) =>
            c.displayName.toLowerCase().contains(q) ||
            c.uid.toLowerCase().contains(q) ||
            c.note.toLowerCase().contains(q))
        .toList(growable: false);
  }

  List<ChatGroup> searchGroups(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return groups
        .where((g) =>
            g.name.toLowerCase().contains(q) ||
            g.id.toLowerCase().contains(q))
        .toList(growable: false);
  }

  /// 本地删除若干条消息（只影响本机，不通知服务端）。
  void deleteMessages(String conversationId, Set<String> msgIds) {
    final list = _messages[conversationId];
    if (list == null || msgIds.isEmpty) return;
    list.removeWhere((m) => msgIds.contains(m.msgId) || msgIds.contains(m.id));

    final conversation = _conversations[conversationId];
    if (conversation != null) {
      if (list.isEmpty) {
        conversation
          ..lastPreview = ''
          ..lastTimestampMs = 0;
      } else {
        final last = list.last;
        conversation
          ..lastPreview = _previewOf(last)
          ..lastTimestampMs = last.timestampMs;
      }
      AppDatabase.instance.conversations.put(
        conversationId,
        conversation.toMap(),
      );
    }
    _persistMessages(conversationId);
    notifyListeners();
  }

  void _persistMessages(String conversationId) {
    final list = _messages[conversationId] ?? const <Message>[];
    AppDatabase.instance.messages.put(
      conversationId,
      list.map((m) => m.toMap()).toList(growable: false),
    );
  }

  static String _previewOf(Message message) {
    if (message.recalled) return '撤回了一条消息';
    return switch (message.kind) {
      MessageKind.text => message.content,
      MessageKind.image => '[图片]',
      MessageKind.video => '[视频]',
      MessageKind.file => '[文件] ${message.fileName ?? ''}'.trim(),
    };
  }
}

/// 一条消息搜索结果：带上所属会话，点开直接进对应聊天。
class MessageHit {
  const MessageHit({
    required this.conversation,
    required this.message,
    required this.title,
  });

  final Conversation conversation;
  final Message message;
  final String title;
}
