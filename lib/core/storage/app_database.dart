import 'package:hive_flutter/hive_flutter.dart';

/// 本地存储（Hive）：联系人 / 会话 / 消息。
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const String boxContacts = 'contacts';
  static const String boxConversations = 'conversations';
  static const String boxMessages = 'messages';
  static const String boxGroups = 'groups';
  static const String boxFavorites = 'favorites';
  static const String boxOutbox = 'outbox';

  late Box _contacts;
  late Box _conversations;
  late Box _messages;
  late Box _groups;
  late Box _favorites;
  late Box _outbox;

  Future<void> init() async {
    await Hive.initFlutter();
    _contacts = await Hive.openBox(boxContacts);
    _conversations = await Hive.openBox(boxConversations);
    _messages = await Hive.openBox(boxMessages);
    _groups = await Hive.openBox(boxGroups);
    _favorites = await Hive.openBox(boxFavorites);
    _outbox = await Hive.openBox(boxOutbox);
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

  Future<void> put(Box box, String key, Map<String, dynamic> value) =>
      box.put(key, value);

  Future<void> putRaw(Box box, String key, Object? value) => box.put(key, value);

  Future<void> delete(Box box, String key) => box.delete(key);
}
