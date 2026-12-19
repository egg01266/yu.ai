import 'dart:async';

import 'package:hive_flutter/hive_flutter.dart';

/// 本地存储（Hive）：联系人 / 会话 / 消息。
///
/// 每个登录账号一套独立的盒子（名字后面带账号指纹），换号时切到另一组，
/// 聊天记录不会串到别人名下。
///
/// 关键约定：**换号时不关闭旧盒子**，只是把「当前账号」指针换成新的一组。
/// 以前这里是 close 掉七个盒子再打开新的，结果是任何在切换窗口里还在跑的
/// 异步写（发送队列补发、收到 presence 后回写会话、meta 落盘）都会撞上已经
/// 关闭的 Box，直接抛 `HiveError: Box has already been closed.`，
/// 也就是「应用出了点问题」那个弹窗。现在旧盒子留在池子里继续可用，
/// 同一个盒子重复 switch 也只会拿到池子里的实例，不会再出现关一半的状态。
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

  /// 已经打开的分区：scope（'' 表示未分区老数据）→ 七个盒子。
  final Map<String, _AccountBoxes> _opened = <String, _AccountBoxes>{};

  _AccountBoxes _current = const _AccountBoxes.empty();
  String _accountKey = '';
  String get accountKey => _accountKey;

  /// 切换串行化：两次 switchAccount 交叉跑会把「打开」和「迁移」交错，
  /// 以前就是这么把盒子关掉两次的。
  Future<void>? _switching;

  Future<void> init() async {
    await Hive.initFlutter();
    await _activate('');
  }

  /// 账号分区名：短、稳定、可读，避免直接用 uid 里可能的大小写/符号。
  static String _scope(String accountKey) {
    if (accountKey.isEmpty) return '';
    var hash = 0x811c9dc5;
    for (final unit in accountKey.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  String _boxName(String base, String scope) =>
      scope.isEmpty ? base : '${base}_$scope';

  /// 打开（或复用）某个分区的七个盒子。
  Future<_AccountBoxes> _openScope(String scope) async {
    final cached = _opened[scope];
    if (cached != null && cached.isOpen) return cached;
    final boxes = _AccountBoxes(
      contacts: await Hive.openBox(_boxName(boxContacts, scope)),
      conversations: await Hive.openBox(_boxName(boxConversations, scope)),
      messages: await Hive.openBox(_boxName(boxMessages, scope)),
      groups: await Hive.openBox(_boxName(boxGroups, scope)),
      favorites: await Hive.openBox(_boxName(boxFavorites, scope)),
      outbox: await Hive.openBox(_boxName(boxOutbox, scope)),
      meta: await Hive.openBox(_boxName(boxMeta, scope)),
    );
    _opened[scope] = boxes;
    return boxes;
  }

  Future<void> _activate(String accountKey) async {
    final scope = _scope(accountKey);
    final boxes = await _openScope(scope);
    _current = boxes;
    _accountKey = accountKey;
  }

  /// 切换到某个账号的分区。第一次切过去时，把升级前没有分区的旧记录
  /// 整批搬进这个账号（旧版本只有当前账号的数据），搬完清空旧盒子。
  Future<void> switchAccount(String accountKey) {
    final next = accountKey.trim();
    final pending = _switching;
    if (pending != null) {
      // 有切换在跑：等它结束再按最新请求算一次（期间可能又换过号）。
      return pending.then((_) => switchAccount(next));
    }
    if (next == _accountKey) return Future<void>.value();
    final task = _switchTo(next);
    _switching = task;
    return task.whenComplete(() {
      if (identical(_switching, task)) _switching = null;
    });
  }

  Future<void> _switchTo(String next) async {
    // 只有从「未分区」切出去时才需要认领老数据。
    final legacy = <String, Map<dynamic, dynamic>>{};
    if (_accountKey.isEmpty) {
      final source = _current;
      for (final entry in {
        boxContacts: source.contacts,
        boxConversations: source.conversations,
        boxMessages: source.messages,
        boxGroups: source.groups,
        boxFavorites: source.favorites,
        boxOutbox: source.outbox,
      }.entries) {
        final box = entry.value;
        if (box != null && box.isOpen && box.isNotEmpty) {
          legacy[entry.key] = Map<dynamic, dynamic>.from(box.toMap());
        }
      }
    }

    // 先打开新分区，再切指针：中间任何写入都还有可用的旧盒子。
    final boxes = await _openScope(_scope(next));
    if (legacy.isNotEmpty) {
      await boxes.contacts!.putAll(legacy[boxContacts] ?? const {});
      await boxes.conversations!.putAll(legacy[boxConversations] ?? const {});
      await boxes.messages!.putAll(legacy[boxMessages] ?? const {});
      await boxes.groups!.putAll(legacy[boxGroups] ?? const {});
      await boxes.favorites!.putAll(legacy[boxFavorites] ?? const {});
      await boxes.outbox!.putAll(legacy[boxOutbox] ?? const {});
      // 老盒子留着不关（可能还有异步写指向它），只清数据，避免重复认领。
      final old = _current;
      for (final box in [
        old.contacts,
        old.conversations,
        old.messages,
        old.groups,
        old.favorites,
        old.outbox,
      ]) {
        if (box != null && box.isOpen) {
          try {
            await box.clear();
          } catch (_) {
            // 老盒子已经被系统回收/关闭就跳过，不影响新账号。
          }
        }
      }
    }

    _current = boxes;
    _accountKey = next;
  }

  /// 退出登录：只把指针挪到未分区那组，不关任何盒子（同 switchAccount 的约定）。
  Future<void> detachAccount() => _activate('');

  Box get contacts => _current.contacts!;
  Box get conversations => _current.conversations!;

  /// 消息按会话分片：一个会话一条记录，键是会话 id，值是消息数组。
  Box get messages => _current.messages!;

  /// 群信息（群名 / 成员数 / 群主）。
  Box get groups => _current.groups!;

  /// 收藏的消息（本地，按条存）。
  Box get favorites => _current.favorites!;

  /// 待发送队列：切后台 / 杀进程后重开还要接着发。
  Box get outbox => _current.outbox!;

  Box get meta => _current.meta!;

  Future<void> put(Box box, String key, Map<String, dynamic> value) =>
      box.put(key, value);

  Future<void> putRaw(Box box, String key, Object? value) => box.put(key, value);

  Future<void> delete(Box box, String key) => box.delete(key);
}

/// 一个账号分区的七个盒子；`empty()` 只在 `init()` 之前短暂存在。
class _AccountBoxes {
  final Box? contacts;
  final Box? conversations;
  final Box? messages;
  final Box? groups;
  final Box? favorites;
  final Box? outbox;
  final Box? meta;

  const _AccountBoxes({
    required this.contacts,
    required this.conversations,
    required this.messages,
    required this.groups,
    required this.favorites,
    required this.outbox,
    required this.meta,
  });

  const _AccountBoxes.empty()
      : contacts = null,
        conversations = null,
        messages = null,
        groups = null,
        favorites = null,
        outbox = null,
        meta = null;

  bool get isOpen => meta?.isOpen ?? false;
}
