import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/storage/app_database.dart';
import '../models/contact.dart';
import '../models/conversation.dart';
import '../models/message.dart';

/// 联系人 / 会话 / 消息的本地状态与持久化。
///
/// 当前只有本地库：发出的消息直接落盘，没有任何网络传输，
/// 接服务端或 P2P 时在这一层加传输通道即可。
class ChatStore extends ChangeNotifier {
  final Map<String, Contact> _contacts = {};
  final Map<String, Conversation> _conversations = {};
  final Map<String, List<Message>> _messages = {};

  final Random _random = Random();

  bool _ready = false;
  bool get ready => _ready;

  // ---------------------------------------------------------------- 加载

  Future<void> load() async {
    final db = AppDatabase.instance;

    for (final key in db.contacts.keys) {
      final raw = db.contacts.get(key);
      if (raw is Map) {
        final c = Contact.fromMap(raw.cast<String, dynamic>());
        _contacts[c.id] = c;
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

  /// 会话列表：有消息的排前面。
  List<Conversation> get conversations {
    final list = _conversations.values.toList()
      ..sort((a, b) => b.lastTimestampMs.compareTo(a.lastTimestampMs));
    return list;
  }

  List<Contact> get contacts {
    final list = _contacts.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  Contact? contactOf(String id) => _contacts[id];

  Conversation? conversationOf(String id) => _conversations[id];

  List<Message> messagesOf(String conversationId) {
    final list = _messages[conversationId];
    if (list == null) return const [];
    return List<Message>.unmodifiable(list);
  }

  int get totalUnread =>
      _conversations.values.fold(0, (sum, c) => sum + c.unread);

  /// 会话对应的标题：优先备注名，其次联系人名。
  String titleOf(Conversation c) {
    final contact = _contacts[c.contactId];
    if (contact == null) return '未知会话';
    return contact.name;
  }

  // ---------------------------------------------------------------- 联系人

  Future<Contact> addContact(String name, {String note = ''}) async {
    final contact = Contact(
      id: _newId('c'),
      name: name.trim(),
      note: note.trim(),
      seed: _random.nextInt(1 << 30),
    );
    _contacts[contact.id] = contact;
    await AppDatabase.instance.contacts.put(contact.id, contact.toMap());
    notifyListeners();
    return contact;
  }

  Future<void> renameContact(String id, String name) async {
    final contact = _contacts[id];
    if (contact == null) return;
    contact.name = name.trim();
    await AppDatabase.instance.contacts.put(id, contact.toMap());
    notifyListeners();
  }

  Future<void> updateContactNote(String id, String note) async {
    final contact = _contacts[id];
    if (contact == null) return;
    contact.note = note.trim();
    await AppDatabase.instance.contacts.put(id, contact.toMap());
    notifyListeners();
  }

  Future<void> deleteContact(String id) async {
    _contacts.remove(id);
    await AppDatabase.instance.contacts.delete(id);
    await deleteConversation(id);
  }

  // ---------------------------------------------------------------- 会话

  /// 打开与某个联系人的会话，没有就新建。
  Future<Conversation> openWith(Contact contact) async {
    final existing = _conversations[contact.id];
    if (existing != null) return existing;
    final conversation = Conversation(id: contact.id, contactId: contact.id);
    _conversations[conversation.id] = conversation;
    _messages[conversation.id] = <Message>[];
    await AppDatabase.instance.conversations
        .put(conversation.id, conversation.toMap());
    notifyListeners();
    return conversation;
  }

  Future<void> markRead(String conversationId) async {
    final conversation = _conversations[conversationId];
    if (conversation == null || conversation.unread == 0) return;
    conversation.unread = 0;
    await AppDatabase.instance.conversations
        .put(conversationId, conversation.toMap());
    notifyListeners();
  }

  Future<void> deleteConversation(String conversationId) async {
    _conversations.remove(conversationId);
    _messages.remove(conversationId);
    await AppDatabase.instance.conversations.delete(conversationId);
    await AppDatabase.instance.messages.delete(conversationId);
    notifyListeners();
  }

  Future<void> clearHistory(String conversationId) async {
    _messages[conversationId] = <Message>[];
    final conversation = _conversations[conversationId];
    if (conversation != null) {
      conversation.lastPreview = '';
      conversation.lastTimestampMs = 0;
      conversation.unread = 0;
      await AppDatabase.instance.conversations
          .put(conversationId, conversation.toMap());
    }
    await AppDatabase.instance.messages.put(conversationId, <dynamic>[]);
    notifyListeners();
  }

  // ---------------------------------------------------------------- 消息

  Future<Message> sendText(String conversationId, String text) async {
    final content = text.trim();
    final message = Message(
      id: _newId('m'),
      outgoing: true,
      kind: MessageKind.text,
      content: content,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _append(conversationId, message, preview: content);
    return message;
  }

  Future<Message> sendImage(String conversationId, String path) async {
    final message = Message(
      id: _newId('m'),
      outgoing: true,
      kind: MessageKind.image,
      content: path,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _append(conversationId, message, preview: '[图片]');
    return message;
  }

  /// 接收一条对方发来的消息（接上传输层后由网络回调调用）。
  Future<Message> receiveText(
    String conversationId,
    String text, {
    bool silent = false,
  }) async {
    final message = Message(
      id: _newId('m'),
      outgoing: false,
      kind: MessageKind.text,
      content: text,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _append(conversationId, message, preview: text, unread: !silent);
    return message;
  }

  Future<void> _append(
    String conversationId,
    Message message, {
    required String preview,
    bool unread = false,
  }) async {
    final list = _messages.putIfAbsent(conversationId, () => <Message>[]);
    list.add(message);

    final conversation = _conversations.putIfAbsent(
      conversationId,
      () => Conversation(id: conversationId, contactId: conversationId),
    );
    conversation
      ..lastTimestampMs = message.timestampMs
      ..lastPreview = preview
      ..unread = unread ? conversation.unread + 1 : conversation.unread;

    final db = AppDatabase.instance;
    await db.messages.put(
      conversationId,
      list.map((m) => m.toMap()).toList(growable: false),
    );
    await db.conversations.put(conversationId, conversation.toMap());
    notifyListeners();
  }

  String _newId(String prefix) =>
      '$prefix${DateTime.now().microsecondsSinceEpoch}${_random.nextInt(1000)}';
}
