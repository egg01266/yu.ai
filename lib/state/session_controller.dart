import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/media/media_store.dart';
import '../core/storage/app_database.dart';
import '../models/chat_message.dart';
import '../models/chat_role.dart';
import '../models/chat_session.dart';
import '../models/favorite_item.dart';
import '../models/memory_note.dart';

/// 会话 / 收藏 / 记忆状态。
///
/// 会话元数据存 `sessions` 箱，消息存 `session_messages` 箱（按会话分片）。
/// 启动时只读元数据，进哪个会话才把那一段消息读进来；离开时再写回并
/// 从内存里卸掉（原版的「会话切换与退役落盘」）。
class SessionController extends ChangeNotifier {
  final AppDatabase _db = AppDatabase.instance;

  final List<ChatSession> _sessions = [];
  final List<FavoriteItem> _favorites = [];
  final List<MemoryNote> _memories = [];

  /// 已经把消息读进内存的会话 id。
  final Set<String> _loaded = {};

  /// 当前打开的会话；插件要读写「当前会话」时靠它。
  String activeSessionId = '';

  List<ChatSession> get sessions => List.unmodifiable(_sessions);
  List<FavoriteItem> get favorites => List.unmodifiable(_favorites);
  List<MemoryNote> get memories => List.unmodifiable(_memories);

  Future<void> load() async {
    _sessions.clear();
    _loaded.clear();
    for (final raw in _db.sessions.values) {
      if (raw is! Map) continue;
      final map = raw.cast<String, dynamic>();
      final s = ChatSession.fromMap(map);
      // 老数据：消息还塞在会话那条记录里，搬进分片箱并改写成纯元数据。
      if (map['messages'] is List) {
        await _writeShard(s);
        await _db.put(_db.sessions, s.id, s.toMetaMap());
        s.messages = [];
      }
      _sessions.add(s);
    }
    _favorites
      ..clear()
      ..addAll(_db.favorites.values
          .map((e) => FavoriteItem.fromMap((e as Map).cast<String, dynamic>())));
    _memories
      ..clear()
      ..addAll(_db.memories.values
          .map((e) => MemoryNote.fromMap((e as Map).cast<String, dynamic>())));
    _sort();
    notifyListeners();
  }

  void _sort() {
    _sessions.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.updatedAtMs.compareTo(a.updatedAtMs);
    });
  }

  ChatSession? getSession(String id) {
    for (final s in _sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  // ---------------------------------------------------------------- 分片读写

  static String previewOf(List<ChatMessage> messages) {
    if (messages.isEmpty) return '';
    final last = messages.last;
    if (last.meta['merged'] is List) return '[聊天记录]';
    if (last.meta['revoked'] == true) return '已撤回了一条消息';
    final text = last.content.replaceAll('\n', ' ').trim();
    return text.length > 40 ? '${text.substring(0, 40)}…' : text;
  }

  Future<void> _writeShard(ChatSession s) async {
    s.lastPreview = previewOf(s.messages);
    s.messageCount = s.messages.length;
    await _db.putRaw(
      _db.messages,
      s.id,
      s.messages.map((e) => e.toMap()).toList(),
    );
  }

  Future<void> _persistSession(ChatSession s) async {
    await _writeShard(s);
    await _db.put(_db.sessions, s.id, s.toMetaMap());
  }

  /// 把会话的消息从分片箱读进内存（已加载则直接返回）。
  Future<void> _ensureLoaded(ChatSession s) async {
    if (_loaded.contains(s.id)) return;
    final shard = _db.messages.get(s.id);
    final list = <ChatMessage>[];
    if (shard is List) {
      for (final item in shard) {
        if (item is Map) {
          list.add(ChatMessage.fromMap(item.cast<String, dynamic>()));
        }
      }
    }
    s.messages = list;
    _loaded.add(s.id);
  }

  /// 打开会话：读消息、清未读、记为当前会话。
  Future<void> activateSession(String id) async {
    final s = getSession(id);
    if (s == null) return;
    await _ensureLoaded(s);
    activeSessionId = id;
    if (s.unreadCount != 0) {
      s.unreadCount = 0;
      await _db.put(_db.sessions, s.id, s.toMetaMap());
    }
    notifyListeners();
  }

  /// 离开会话：写回分片，然后把这批消息从内存里卸掉。
  ///
  /// 列表页靠 [ChatSession.lastPreview] 继续显示预览，不需要常驻消息。
  Future<void> deactivateSession(String id) async {
    final s = getSession(id);
    if (s == null) return;
    if (_loaded.contains(id)) {
      await _writeShard(s);
      s.messages = [];
      _loaded.remove(id);
    }
    if (activeSessionId == id) activeSessionId = '';
    notifyListeners();
  }

  /// 搜索前把全部消息读回内存（跨会话按内容搜索要用）。
  Future<void> ensureMessagesLoaded() async {
    var changed = false;
    for (final s in _sessions) {
      if (!_loaded.contains(s.id)) {
        await _ensureLoaded(s);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  Future<List<ChatMessage>> recentMessages(int limit) async {
    final s = getSession(activeSessionId);
    if (s == null) return const [];
    await _ensureLoaded(s);
    if (s.messages.length <= limit) return List.of(s.messages);
    return s.messages.sublist(s.messages.length - limit);
  }

  /// 插件以助手身份往当前会话追加一条消息。
  Future<bool> appendFromExtension({
    required String role,
    required String content,
  }) async {
    final s = getSession(activeSessionId);
    if (s == null) return false;
    await _ensureLoaded(s);
    s.messages.add(ChatMessage(
      id: 'e${DateTime.now().microsecondsSinceEpoch}',
      role: role == 'system' ? ChatRole.system : ChatRole.assistant,
      content: content,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    ));
    s.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    await _persistSession(s);
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------- 会话

  Future<ChatSession> createSession({
    String? title,
    String personaId = '',
    String personaName = '',
    String greeting = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final s = ChatSession(
      id: 's$now${_sessions.length}',
      title: title?.trim().isNotEmpty == true ? title!.trim() : '新会话',
      createdAtMs: now,
      updatedAtMs: now,
      personaId: personaId,
      personaName: personaName,
    );
    // 人设自带开场白时，落一条助手消息，进聊天页就能看到「对方先开口」。
    if (greeting.trim().isNotEmpty) {
      s.messages.add(ChatMessage(
        id: 'a$now',
        role: ChatRole.assistant,
        content: greeting.trim(),
        timestampMs: now,
      ));
    }
    _sessions.add(s);
    _loaded.add(s.id);
    await _persistSession(s);
    _sort();
    notifyListeners();
    return s;
  }

  /// 某个角色最近一次的会话；没有就返回 null。
  ChatSession? sessionOfPersona(String personaId) {
    for (final s in _sessions) {
      if (s.personaId == personaId) return s;
    }
    return null;
  }

  /// 角色信息改名后，同步已有会话的标题与署名。
  Future<void> syncPersonaName(String personaId, String name) async {
    var changed = false;
    for (final s in _sessions.where((e) => e.personaId == personaId)) {
      s.personaName = name;
      if (s.title == '新会话' || s.title.isEmpty) s.title = name;
      await _db.put(_db.sessions, s.id, s.toMetaMap());
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> renameSession(String id, String title) async {
    final s = getSession(id);
    if (s == null) return;
    s.title = title.trim().isEmpty ? s.title : title.trim();
    s.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    await _db.put(_db.sessions, s.id, s.toMetaMap());
    _sort();
    notifyListeners();
  }

  Future<void> togglePin(String id) async {
    final s = getSession(id);
    if (s == null) return;
    s.pinned = !s.pinned;
    await _db.put(_db.sessions, s.id, s.toMetaMap());
    _sort();
    notifyListeners();
  }

  /// 设置 / 清除某个会话的聊天背景。
  Future<void> setBackground(String id, String path) async {
    final s = getSession(id);
    if (s == null) return;
    final old = s.bgPath;
    s.bgPath = path;
    await _db.put(_db.sessions, id, s.toMetaMap());
    notifyListeners();
    if (old.isNotEmpty && old != path) await MediaStore.delete(old);
  }

  Future<void> deleteSession(String id) async {
    final target = getSession(id);
    _sessions.removeWhere((e) => e.id == id);
    _loaded.remove(id);
    await _db.delete(_db.sessions, id);
    await _db.delete(_db.messages, id);
    if (target != null && target.bgPath.isNotEmpty) {
      await MediaStore.delete(target.bgPath);
    }
    notifyListeners();
  }

  Future<void> addMessage(String sessionId, ChatMessage msg) async {
    final s = getSession(sessionId);
    if (s == null) return;
    await _ensureLoaded(s);
    s.messages.add(msg);
    s.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (msg.role == ChatRole.user && s.messages.length == 1) {
      s.title = msg.content.length > 18
          ? '${msg.content.substring(0, 18)}…'
          : msg.content;
    }
    // 不是当前打开的会话，就把未读数加上去。
    if (msg.role != ChatRole.user && activeSessionId != sessionId) {
      s.unreadCount += 1;
    }
    await _persistSession(s);
    _sort();
    notifyListeners();
  }

  Future<void> updateMessage(String sessionId, ChatMessage msg) async {
    final s = getSession(sessionId);
    if (s == null) return;
    await _persistSession(s);
    notifyListeners();
  }

  /// 撤回：不真删，留个占位，原消息内容从存储里清掉。
  Future<void> revokeMessage(String sessionId, String messageId) async {
    final s = getSession(sessionId);
    if (s == null) return;
    await _ensureLoaded(s);
    final idx = s.messages.indexWhere((e) => e.id == messageId);
    if (idx < 0) return;
    final msg = s.messages[idx];
    msg.content = '';
    msg.meta['revoked'] = true;
    s.revokedIds.add(messageId);
    await _persistSession(s);
    notifyListeners();
  }

  Future<void> deleteMessages(String sessionId, Iterable<String> ids) async {
    final s = getSession(sessionId);
    if (s == null) return;
    await _ensureLoaded(s);
    final set = ids.toSet();
    s.messages.removeWhere((e) => set.contains(e.id));
    await _persistSession(s);
    notifyListeners();
  }

  Future<void> toggleFavoriteMessage(String sessionId, String messageId) async {
    final s = getSession(sessionId);
    if (s == null) return;
    await _ensureLoaded(s);
    final msg = s.messages.firstWhere((e) => e.id == messageId);
    msg.favorite = !msg.favorite;
    if (msg.favorite) {
      final now = DateTime.now().millisecondsSinceEpoch;
      _favorites.insert(
        0,
        FavoriteItem(
          id: 'f$now',
          messageContent: msg.content,
          messageTimeMs: msg.timestampMs,
          favoriteTimeMs: now,
          personaName: s.personaName,
        ),
      );
      await _db.put(_db.favorites, _favorites.first.id, _favorites.first.toMap());
    } else {
      // 先定位要删的收藏，再删，避免空列表越界或误删其它条目。
      final idx = _favorites.indexWhere(
        (e) => e.messageContent == msg.content && e.personaName == s.personaName,
      );
      if (idx >= 0) {
        final favId = _favorites[idx].id;
        _favorites.removeAt(idx);
        await _db.delete(_db.favorites, favId);
      }
    }
    await _persistSession(s);
    notifyListeners();
  }

  Future<void> deleteMessage(String sessionId, String messageId) =>
      deleteMessages(sessionId, [messageId]);

  /// 逐条转发：把选中的消息原样复制到目标会话。
  Future<int> forwardMessages(
    String targetSessionId,
    List<ChatMessage> picked, {
    String fromTitle = '',
  }) async {
    final s = getSession(targetSessionId);
    if (s == null) return 0;
    await _ensureLoaded(s);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < picked.length; i++) {
      final src = picked[i];
      s.messages.add(ChatMessage(
        id: 'fwd$now$i',
        role: src.role,
        content: src.content,
        timestampMs: now + i,
        meta: {'forwardedFrom': fromTitle},
      ));
    }
    s.updatedAtMs = now;
    if (activeSessionId != targetSessionId) s.unreadCount += picked.length;
    await _persistSession(s);
    _sort();
    notifyListeners();
    return picked.length;
  }

  /// 合并转发：把选中的消息打包成一张「聊天记录」卡片。
  Future<void> forwardMerged(
    String targetSessionId,
    List<ChatMessage> picked, {
    String fromTitle = '',
  }) async {
    final s = getSession(targetSessionId);
    if (s == null) return;
    await _ensureLoaded(s);
    final now = DateTime.now().millisecondsSinceEpoch;
    s.messages.add(ChatMessage(
      id: 'merge$now',
      role: ChatRole.assistant,
      content: '聊天记录',
      timestampMs: now,
      meta: {
        'merged': [
          for (final m in picked)
            {
              'role': m.role.code,
              'content': m.content,
              'time': m.timestampMs,
            }
        ],
        'mergedFrom': fromTitle,
      },
    ));
    s.updatedAtMs = now;
    if (activeSessionId != targetSessionId) s.unreadCount += 1;
    await _persistSession(s);
    _sort();
    notifyListeners();
  }

  // ---------------------------------------------------------------- 导入导出

  Future<String> exportSessionJson(String sessionId) async {
    final s = getSession(sessionId);
    if (s == null) return '{}';
    await _ensureLoaded(s);
    return const JsonEncoder.withIndent('  ').convert(s.toMap());
  }

  /// 导入一段会话 JSON（导出格式）。返回新建的会话，解析失败返回 null。
  Future<ChatSession?> importSessionJson(String raw) async {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final map = data.cast<String, dynamic>();
      final now = DateTime.now().millisecondsSinceEpoch;
      final baseTitle = (map['title'] as String? ?? '导入的会话').trim();
      final s = ChatSession.fromMap({
        ...map,
        'id': 'imp$now',
        'createdAtMs': (map['createdAtMs'] as num? ?? now).toInt(),
        'updatedAtMs': (map['updatedAtMs'] as num? ?? now).toInt(),
        'title': baseTitle.isEmpty ? '导入的会话' : baseTitle,
      });
      for (final m in s.messages) {
        m.meta['imported'] = true;
      }
      _sessions.add(s);
      _loaded.add(s.id);
      await _persistSession(s);
      _sort();
      notifyListeners();
      return s;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- 统计

  /// 单个会话的统计。会话未加载时先读回来。
  Future<Map<String, num>> sessionStats(String sessionId) async {
    final s = getSession(sessionId);
    if (s == null) return const {};
    await _ensureLoaded(s);
    var mine = 0, theirs = 0, chars = 0, longest = 0;
    final days = <String>{};
    for (final m in s.messages) {
      if (m.meta['revoked'] == true) continue;
      if (m.role == ChatRole.user) {
        mine++;
      } else if (m.role == ChatRole.assistant) {
        theirs++;
      }
      chars += m.content.length;
      if (m.content.length > longest) longest = m.content.length;
      final d = DateTime.fromMillisecondsSinceEpoch(m.timestampMs);
      days.add('${d.year}-${d.month}-${d.day}');
    }
    return {
      'total': s.messages.where((m) => m.meta['revoked'] != true).length,
      'mine': mine,
      'theirs': theirs,
      'chars': chars,
      'longest': longest,
      'days': days.length,
      'firstMs': s.messages.isEmpty ? 0 : s.messages.first.timestampMs,
      'lastMs': s.messages.isEmpty ? 0 : s.messages.last.timestampMs,
    };
  }

  bool isFavoriteContent(String content) =>
      _favorites.any((e) => e.messageContent == content);

  Future<void> removeFavorite(String id) async {
    _favorites.removeWhere((e) => e.id == id);
    await _db.delete(_db.favorites, id);
    notifyListeners();
  }

  // ---------------------------------------------------------------- 搜索

  List<ChatSession> searchSessions(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return sessions;
    return _sessions
        .where((s) =>
            s.title.toLowerCase().contains(q) ||
            s.lastPreview.toLowerCase().contains(q) ||
            s.messages.any((m) => m.content.toLowerCase().contains(q)))
        .toList();
  }

  // ---- 记忆 ----

  Future<MemoryNote> addMemory({
    required String title,
    required String content,
    List<String> tags = const [],
    String? sourceSessionId,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final m = MemoryNote(
      id: 'm$now${_memories.length}',
      title: title,
      content: content,
      tags: tags,
      createdAtMs: now,
      updatedAtMs: now,
      sourceSessionId: sourceSessionId,
    );
    _memories.insert(0, m);
    await _db.put(_db.memories, m.id, m.toMap());
    notifyListeners();
    return m;
  }

  Future<void> updateMemory(
    String id, {
    String? title,
    String? content,
    List<String>? tags,
  }) async {
    final m = _memories.firstWhere((e) => e.id == id);
    if (title != null) m.title = title;
    if (content != null) m.content = content;
    if (tags != null) m.tags = tags;
    m.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    await _db.put(_db.memories, id, m.toMap());
    notifyListeners();
  }

  Future<void> deleteMemory(String id) async {
    _memories.removeWhere((e) => e.id == id);
    await _db.delete(_db.memories, id);
    notifyListeners();
  }
}
