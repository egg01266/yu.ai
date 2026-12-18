import 'package:hive_flutter/hive_flutter.dart';

/// 本地存储（Hive）：联系人 / 会话 / 消息。
///
/// 每个登录账号一套独立的盒子（名字后面带账号指纹），
/// 换号时整组关闭再打开，聊天记录不会串到别人名下。
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const String boxContacts = 'contacts';
  static const String boxConversations = 'conversations';
  static const String boxMessages = 'messages';
  static const String boxGroups = 'groups';
  static const String boxFavorites = 'favorites';
  static const String boxOutbox = 'outbox';
  static const String boxMeta = 'meta';

  late Box _contacts;
  late Box _conversations;
  late Box _messages;
  late Box _groups;
  late Box _favorites;
  late Box _outbox;
  late Box _meta;

  String _accountKey = '';
  String get accountKey => _accountKey;

  Future<void> init() async {
    await Hive.initFlutter();
    await _openAll('');
  }

  /// 账号分区名：短、稳定、可读，避免直接用 uid 里可能有的大小写/符号。
  static String _scope(String accountKey) {
    if (accountKey.isEmpty) return '';
    var hash = 0x811c9dc5;
    for (final unit in accountKey.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  String _boxName(String base) {
    final scope = _scope(_accountKey);
    return scope.isEmpty ? base : '${base}_$scope';
  }

  Future<void> _openAll(String accountKey) async {
    _accountKey = accountKey;
    _contacts = await Hive.openBox(_boxName(boxContacts));
    _conversations = await Hive.openBox(_boxName(boxConversations));
    _messages = await Hive.openBox(_boxName(boxMessages));
    _groups = await Hive.openBox(_boxName(boxGroups));
    _favorites = await Hive.openBox(_boxName(boxFavorites));
    _outbox = await Hive.openBox(_boxName(boxOutbox));
    _meta = await Hive.openBox(_boxName(boxMeta));
  }

  /// 切换到某个账号的分区。第一次切过去时，把升级前没有分区的旧记录
  /// 整批搬进这个账号（旧版本只有当前账号的数据），搬完清空旧盒子。
  Future<void> switchAccount(String accountKey) async {
    final next = accountKey.trim();
    if (next == _accountKey) return;
    final legacy = <String, Map<dynamic, dynamic>>{};
    if (_accountKey.isEmpty) {
      for (final entry in {
        boxContacts: _contacts,
        boxConversations: _conversations,
        boxMessages: _messages,
        boxGroups: _groups,
        boxFavorites: _favorites,
        boxOutbox: _outbox,
      }.entries) {
        if (entry.value.isNotEmpty) {
          legacy[entry.key] = Map<dynamic, dynamic>.from(entry.value.toMap());
        }
      }
    }
    await _closeAll();
    await _openAll(next);
    // 旧数据只认领一次。
    if (legacy.isNotEmpty) {
      await _contacts.putAll(legacy[boxContacts] ?? const {});
      await _conversations.putAll(legacy[boxConversations] ?? const {});
      await _messages.putAll(legacy[boxMessages] ?? const {});
      await _groups.putAll(legacy[boxGroups] ?? const {});
      await _favorites.putAll(legacy[boxFavorites] ?? const {});
      await _outbox.putAll(legacy[boxOutbox] ?? const {});
      final legacyBoxes = await Future.wait([
        Hive.openBox(boxContacts),
        Hive.openBox(boxConversations),
        Hive.openBox(boxMessages),
        Hive.openBox(boxGroups),
        Hive.openBox(boxFavorites),
        Hive.openBox(boxOutbox),
      ]);
      for (final box in legacyBoxes) {
        await box.clear();
        await box.close();
      }
    }
  }

  Future<void> _closeAll() async {
    await _contacts.close();
    await _conversations.close();
    await _messages.close();
    await _groups.close();
    await _favorites.close();
    await _outbox.close();
    await _meta.close();
  }

  Box get contacts => _contacts;
  Box get conversations => _conversations;

  /// 消息按会话分片：一个会话一条记录，键是会话 id，值是消息数组。
  Box get messages => _messages;

  /// 群信息（群名 / 成员数 / 群主）。
  Box get groups => _groups;

  /// 收藏的消息（本地，按条存）。
  Box get favorites => _favorites;

  /// 待发送队列：切后台 / 杀进程后重开还要接着发。
  Box get outbox => _outbox;

  Box get meta => _meta;

  Future<void> put(Box box, String key, Map<String, dynamic> value) =>
      box.put(key, value);

  Future<void> putRaw(Box box, String key, Object? value) => box.put(key, value);

  Future<void> delete(Box box, String key) => box.delete(key);
}
