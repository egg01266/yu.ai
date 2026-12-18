/// 会话类型：一对一私聊 / 群聊。
enum ConversationKind { dm, group }

/// 一个会话（私聊按 uid 唯一，群聊按群号唯一）。
class Conversation {
  /// `dm:<uid>` 或 `group:<gid>`。
  final String id;

  final ConversationKind kind;

  /// 私聊对端 uid。
  final String peerUid;

  /// 群号（kind == group 时有效）。
  final String groupId;

  /// 群名；私聊里为空，标题取联系人名。
  String groupName;

  int unread;

  int lastTimestampMs;

  String lastPreview;

  /// 本地已同步到的最大消息时间，下次 hello 用它做 sync_since。
  int syncedUntilMs;

  /// 已读游标：我在这个会话里读到哪一条（压红点）。
  int readMine;

  /// 私聊对端读到我哪一条；群聊用 readBy 按成员记。
  int readPeer;

  /// 群成员已读位置：uid -> 读到的 seq。
  Map<String, int> readBy;

  Conversation({
    required this.id,
    required this.kind,
    this.peerUid = '',
    this.groupId = '',
    this.groupName = '',
    this.unread = 0,
    this.lastTimestampMs = 0,
    this.lastPreview = '',
    this.syncedUntilMs = 0,
    this.readMine = 0,
    this.readPeer = 0,
    Map<String, int>? readBy,
  }) : readBy = readBy ?? {};

  bool get isGroup => kind == ConversationKind.group;

  /// 群历史与私聊历史分别按需同步，这里给会话自己的游标。
  int get syncCursor => syncedUntilMs > 0 ? syncedUntilMs : lastTimestampMs;

  DateTime get lastTime =>
      DateTime.fromMillisecondsSinceEpoch(lastTimestampMs);

  Map<String, dynamic> toMap() => {
        'id': id,
        'kind': kind.name,
        'peerUid': peerUid,
        'groupId': groupId,
        'groupName': groupName,
        'unread': unread,
        'lastTimestampMs': lastTimestampMs,
        'lastPreview': lastPreview,
        'syncedUntilMs': syncedUntilMs,
        'readMine': readMine,
        'readPeer': readPeer,
        'readBy': readBy,
      };

  factory Conversation.fromMap(Map<String, dynamic> m) => Conversation(
        id: m['id'] as String,
        kind: ConversationKind.values.firstWhere(
          (k) => k.name == m['kind'],
          orElse: () => ConversationKind.dm,
        ),
        peerUid: (m['peerUid'] as String?) ?? '',
        groupId: (m['groupId'] as String?) ?? '',
        groupName: (m['groupName'] as String?) ?? '',
        unread: (m['unread'] as num?)?.toInt() ?? 0,
        lastTimestampMs: (m['lastTimestampMs'] as num?)?.toInt() ?? 0,
        lastPreview: (m['lastPreview'] as String?) ?? '',
        syncedUntilMs: (m['syncedUntilMs'] as num?)?.toInt() ?? 0,
        readMine: (m['readMine'] as num?)?.toInt() ?? 0,
        readPeer: (m['readPeer'] as num?)?.toInt() ?? 0,
        readBy: (m['readBy'] is Map)
            ? (m['readBy'] as Map).map(
                (key, value) => MapEntry(
                  key.toString(),
                  (value as num?)?.toInt() ?? 0,
                ),
              )
            : const <String, int>{},
      );

  static String dmId(String uid) => 'dm:$uid';

  static String groupIdOf(String gid) => 'group:$gid';
}
