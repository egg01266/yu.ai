/// 记忆条目（对应原工程记忆管理 / 记忆编辑）。
class MemoryNote {
  final String id;
  String title;
  String content;
  List<String> tags;
  int createdAtMs;
  int updatedAtMs;
  String? sourceSessionId;

  MemoryNote({
    required this.id,
    required this.title,
    required this.content,
    required this.createdAtMs,
    required this.updatedAtMs,
    List<String>? tags,
    this.sourceSessionId,
  }) : tags = tags ?? [];

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'content': content,
        'tags': tags,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'sourceSessionId': sourceSessionId,
      };

  factory MemoryNote.fromMap(Map<String, dynamic> m) => MemoryNote(
        id: m['id'] as String,
        title: m['title'] as String? ?? '',
        content: m['content'] as String? ?? '',
        createdAtMs: (m['createdAtMs'] as num? ?? 0).toInt(),
        updatedAtMs: (m['updatedAtMs'] as num? ?? 0).toInt(),
        tags: (m['tags'] as List? ?? []).map((e) => e.toString()).toList(),
        sourceSessionId: m['sourceSessionId'] as String?,
      );
}
