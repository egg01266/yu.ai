/// 一个一对一会话。
class Conversation {
  /// 会话 id，目前一对一聊天直接复用联系人 id。
  final String id;

  final String contactId;

  int unread;

  int lastTimestampMs;

  /// 列表页显示的摘要。
  String lastPreview;

  Conversation({
    required this.id,
    required this.contactId,
    this.unread = 0,
    this.lastTimestampMs = 0,
    this.lastPreview = '',
  });

  DateTime get lastTime =>
      DateTime.fromMillisecondsSinceEpoch(lastTimestampMs);

  Map<String, dynamic> toMap() => {
        'id': id,
        'contactId': contactId,
        'unread': unread,
        'lastTimestampMs': lastTimestampMs,
        'lastPreview': lastPreview,
      };

  factory Conversation.fromMap(Map<String, dynamic> m) => Conversation(
        id: m['id'] as String,
        contactId: (m['contactId'] as String?) ?? m['id'] as String,
        unread: (m['unread'] as num?)?.toInt() ?? 0,
        lastTimestampMs: (m['lastTimestampMs'] as num?)?.toInt() ?? 0,
        lastPreview: (m['lastPreview'] as String?) ?? '',
      );
}
