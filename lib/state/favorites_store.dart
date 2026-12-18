import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/storage/app_database.dart';
import '../models/favorite_item.dart';
import '../models/message.dart';

/// 收藏：本地存，跨会话可查。
class FavoritesStore extends ChangeNotifier {
  static const _key = 'items';

  final List<FavoriteItem> _items = [];
  bool _ready = false;

  bool get ready => _ready;

  List<FavoriteItem> get items {
    final list = List<FavoriteItem>.from(_items)
      ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));
    return List<FavoriteItem>.unmodifiable(list);
  }

  bool contains(String conversationId, String sourceKey) => _items
      .any((f) => f.conversationId == conversationId && f.sourceKey == sourceKey);

  Future<void> load() async {
    final box = AppDatabase.instance.favorites;
    final raw = box.get(_key);
    _items.clear();
    if (raw is List) {
      for (final row in raw) {
        if (row is Map) {
          final item = FavoriteItem.fromMap(row.cast<String, dynamic>());
          if (item.id.isNotEmpty) _items.add(item);
        }
      }
    }
    _ready = true;
    notifyListeners();
  }

  /// 收藏一条消息；返回 false 表示已经在收藏里了。
  Future<bool> add({
    required Message message,
    required String conversationId,
    required String conversationTitle,
    required String sender,
  }) async {
    final sourceKey = _sourceKeyOf(message);
    if (contains(conversationId, sourceKey)) return false;

    final localPath = message.content.isNotEmpty &&
            message.kind != MessageKind.text &&
            File(message.content).existsSync()
        ? message.content
        : null;

    final item = FavoriteItem(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      conversationId: conversationId,
      sourceKey: sourceKey,
      conversationTitle: conversationTitle,
      sender: sender,
      kind: message.kind,
      text: message.kind == MessageKind.text ? message.content : '',
      fileName: message.fileName,
      mime: message.mime,
      fileId: message.fileId,
      localPath: localPath,
      timestampMs: message.timestampMs,
    );
    _items.add(item);
    await _persist();
    notifyListeners();
    return true;
  }

  Future<void> remove(String id) async {
    _items.removeWhere((f) => f.id == id);
    await _persist();
    notifyListeners();
  }

  Future<void> clear() async {
    _items.clear();
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    await AppDatabase.instance.favorites.put(
      _key,
      _items.map((f) => f.toMap()).toList(growable: false),
    );
  }

  static String _sourceKeyOf(Message message) =>
      message.msgId.isNotEmpty ? message.msgId : message.id;
}
