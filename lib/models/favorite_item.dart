import '../models/message.dart';

/// 一条收藏（本地保存，不依赖服务端）。
class FavoriteItem {
  final String id;

  /// 来源会话与消息，用于去重。
  final String conversationId;
  final String sourceKey;

  final String conversationTitle;
  final String sender;
  final MessageKind kind;

  /// 文本内容；图片 / 文件消息里是说明（可能为空）。
  final String text;

  final String? fileName;
  final String? mime;
  final String? fileId;
  final String? localPath;

  final int timestampMs;

  const FavoriteItem({
    required this.id,
    required this.conversationId,
    required this.sourceKey,
    required this.conversationTitle,
    required this.sender,
    required this.kind,
    required this.text,
    required this.timestampMs,
    this.fileName,
    this.mime,
    this.fileId,
    this.localPath,
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(timestampMs);

  String get summary => switch (kind) {
        MessageKind.text => text,
        MessageKind.image => text.isEmpty ? '[图片]' : text,
        MessageKind.video => text.isEmpty ? '[视频]' : text,
        MessageKind.file => text.isEmpty ? '[文件] ${fileName ?? ''}'.trim() : text,
        MessageKind.audio =>
          text.isEmpty ? '[语音] ${fileName ?? ''}'.trim() : text,
      };

  bool get hasAttachment => kind != MessageKind.text;

  Map<String, dynamic> toMap() => {
        'id': id,
        'conversationId': conversationId,
        'sourceKey': sourceKey,
        'conversationTitle': conversationTitle,
        'sender': sender,
        'kind': kind.name,
        'text': text,
        'fileName': fileName,
        'mime': mime,
        'fileId': fileId,
        'localPath': localPath,
        'timestampMs': timestampMs,
      };

  factory FavoriteItem.fromMap(Map<String, dynamic> m) => FavoriteItem(
        id: (m['id'] as String?) ?? '',
        conversationId: (m['conversationId'] as String?) ?? '',
        sourceKey: (m['sourceKey'] as String?) ?? '',
        conversationTitle: (m['conversationTitle'] as String?) ?? '',
        sender: (m['sender'] as String?) ?? '',
        kind: MessageKind.values.firstWhere(
          (k) => k.name == m['kind'],
          orElse: () => MessageKind.text,
        ),
        text: (m['text'] as String?) ?? '',
        fileName: m['fileName'] as String?,
        mime: m['mime'] as String?,
        fileId: m['fileId'] as String?,
        localPath: m['localPath'] as String?,
        timestampMs: (m['timestampMs'] as num?)?.toInt() ?? 0,
      );
}
