import 'package:hive_flutter/hive_flutter.dart';

/// 本地存储（Hive）：会话 / 会话消息分片 / 收藏 / 记忆 / 人设。
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  static const String boxSessions = 'sessions';
  static const String boxMessages = 'session_messages';
  static const String boxFavorites = 'favorites';
  static const String boxMemories = 'memories';
  static const String boxPersonas = 'personas';

  late Box _sessions;
  late Box _messages;
  late Box _favorites;
  late Box _memories;
  late Box _personas;

  Future<void> init() async {
    await Hive.initFlutter();
    _sessions = await Hive.openBox(boxSessions);
    _messages = await Hive.openBox(boxMessages);
    _favorites = await Hive.openBox(boxFavorites);
    _memories = await Hive.openBox(boxMemories);
    _personas = await Hive.openBox(boxPersonas);
  }

  Box get sessions => _sessions;

  /// 消息按会话分片：一条记录存一个会话的消息数组，键是会话 id。
  /// 以前整段会话（元数据 + 消息）写在同一格里，会话越长，改一个字
  /// 就要重写整条，列表页也会把所有消息一起读进内存。
  Box get messages => _messages;

  Box get favorites => _favorites;
  Box get memories => _memories;
  Box get personas => _personas;

  Future<void> put(Box box, String key, Map<String, dynamic> value) =>
      box.put(key, value);

  Future<void> putRaw(Box box, String key, Object? value) => box.put(key, value);

  Future<void> delete(Box box, String key) => box.delete(key);
}
