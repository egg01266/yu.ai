import 'chat_role.dart';

/// 单条聊天消息。
class ChatMessage {
  final String id;
  final ChatRole role;
  String content;
  final int timestampMs;
  bool favorite;
  final String? imagePath;
  final String? imageDesc;
  final Map<String, dynamic> meta;

  ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.timestampMs,
    this.favorite = false,
    this.imagePath,
    this.imageDesc,
    Map<String, dynamic>? meta,
  }) : meta = meta ?? {};

  Map<String, dynamic> toMap() => {
        'id': id,
        'role': role.code,
        'content': content,
        'timestampMs': timestampMs,
        'favorite': favorite,
        'imagePath': imagePath,
        'imageDesc': imageDesc,
        'meta': meta,
      };

  factory ChatMessage.fromMap(Map<String, dynamic> m) => ChatMessage(
        id: m['id'] as String,
        role: ChatRole.fromCode(m['role'] as String?),
        content: m['content'] as String? ?? '',
        timestampMs: (m['timestampMs'] as num? ?? 0).toInt(),
        favorite: m['favorite'] as bool? ?? false,
        imagePath: m['imagePath'] as String?,
        imageDesc: m['imageDesc'] as String?,
        meta: (m['meta'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
}
