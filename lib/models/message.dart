/// 消息类型。
enum MessageKind { text, image }

/// 发送状态（本地先落库，网络层接上后再更新）。
enum DeliveryState { sending, sent, failed }

/// 一条聊天消息。
class Message {
  final String id;

  /// true 表示自己发出的，false 表示对方发来的。
  final bool outgoing;

  final MessageKind kind;

  /// 文本内容；图片消息里存本地文件路径。
  String content;

  final int timestampMs;

  DeliveryState state;

  Message({
    required this.id,
    required this.outgoing,
    required this.kind,
    required this.content,
    required this.timestampMs,
    this.state = DeliveryState.sent,
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(timestampMs);

  Map<String, dynamic> toMap() => {
        'id': id,
        'outgoing': outgoing,
        'kind': kind.name,
        'content': content,
        'timestampMs': timestampMs,
        'state': state.name,
      };

  factory Message.fromMap(Map<String, dynamic> m) => Message(
        id: m['id'] as String,
        outgoing: (m['outgoing'] as bool?) ?? false,
        kind: MessageKind.values.firstWhere(
          (k) => k.name == m['kind'],
          orElse: () => MessageKind.text,
        ),
        content: (m['content'] as String?) ?? '',
        timestampMs: (m['timestampMs'] as num?)?.toInt() ?? 0,
        state: DeliveryState.values.firstWhere(
          (s) => s.name == m['state'],
          orElse: () => DeliveryState.sent,
        ),
      );
}
