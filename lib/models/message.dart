/// 消息类型。
enum MessageKind { text, image, video, file, audio }

/// 发送状态。
enum DeliveryState {
  /// 本机正在发 / 等 ack。
  sending,

  /// 服务端已确认（或收到的消息）。
  sent,

  /// 发出失败。
  failed,

  /// 服务端已写入离线队列，等对方上线。
  queued,
}

/// 一条消息。
class Message {
  final String id;

  /// 协议层 `msg_id`：去重、离线补发、历史回放都靠它。
  String msgId;

  /// true 表示自己发出的。
  final bool outgoing;

  final MessageKind kind;

  /// 文本；图片 / 文件消息里是本地路径。
  String content;

  int timestampMs;

  DeliveryState state;

  /// 收到的帧带 `queued:true` 表示离线补发或历史回放。
  bool queued;

  /// 协议版本：1 普通，2 端到端加密信封。
  int v;

  /// 服务端 seq：已读回执按它比较（对方已读位置 >= 这条 seq 就算已读）。
  int seq;

  /// 附件元数据（file_id、文件名、大小、mime、sha256）。
  String? fileId;
  String? fileName;
  int? fileSize;
  String? mime;
  String? sha256;

  /// 语音时长（毫秒）：发送端录制时算好随附件上送，两端显示同一个数。
  int durationMs;

  /// 上传 / 下载进度 0~1，只在本机内存里用，不落库。
  double progress;

  /// 引用回复：被引用消息的发送者与摘要（协议无原生字段，走文本约定）。
  String? replyName;
  String? replyExcerpt;

  /// 已撤回：内容清空，只留一行“撤回了一条消息”。
  bool recalled;

  /// 群聊里这条消息的发送者昵称（私聊为空，用会话标题就够）。
  String? senderName;

  Message({
    required this.id,
    required this.outgoing,
    required this.kind,
    required this.content,
    required this.timestampMs,
    this.msgId = '',
    this.state = DeliveryState.sent,
    this.queued = false,
    this.v = 1,
    this.seq = 0,
    this.fileId,
    this.fileName,
    this.fileSize,
    this.mime,
    this.sha256,
    this.durationMs = 0,
    this.progress = 0,
    this.replyName,
    this.replyExcerpt,
    this.recalled = false,
    this.senderName,
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(timestampMs);

  Message copyWith({
    String? msgId,
    String? content,
    DeliveryState? state,
    bool? queued,
    int? timestampMs,
    int? seq,
    String? fileId,
    String? fileName,
    int? fileSize,
    String? mime,
    String? sha256,
    int? durationMs,
    double? progress,
  }) =>
      Message(
        id: id,
        msgId: msgId ?? this.msgId,
        outgoing: outgoing,
        kind: kind,
        content: content ?? this.content,
        timestampMs: timestampMs ?? this.timestampMs,
        state: state ?? this.state,
        queued: queued ?? this.queued,
        v: v,
        seq: seq ?? this.seq,
        fileId: fileId ?? this.fileId,
        fileName: fileName ?? this.fileName,
        fileSize: fileSize ?? this.fileSize,
        mime: mime ?? this.mime,
        sha256: sha256 ?? this.sha256,
        durationMs: durationMs ?? this.durationMs,
        progress: progress ?? this.progress,
        replyName: replyName,
        replyExcerpt: replyExcerpt,
        recalled: recalled,
        senderName: senderName,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'msgId': msgId,
        'outgoing': outgoing,
        'kind': kind.name,
        'content': content,
        'timestampMs': timestampMs,
        'state': state.name,
        'queued': queued,
        'v': v,
        'seq': seq,
        'fileId': fileId,
        'fileName': fileName,
        'fileSize': fileSize,
        'mime': mime,
        'sha256': sha256,
        'durationMs': durationMs,
        'replyName': replyName,
        'replyExcerpt': replyExcerpt,
        'recalled': recalled,
        'senderName': senderName,
      };

  factory Message.fromMap(Map<String, dynamic> m) => Message(
        id: m['id'] as String,
        msgId: (m['msgId'] as String?) ?? '',
        outgoing: (m['outgoing'] as bool?) ?? false,
        kind: _kindOf(m),
        content: (m['content'] as String?) ?? '',
        timestampMs: (m['timestampMs'] as num?)?.toInt() ?? 0,
        state: DeliveryState.values.firstWhere(
          (s) => s.name == m['state'],
          orElse: () => DeliveryState.sent,
        ),
        queued: (m['queued'] as bool?) ?? false,
        v: (m['v'] as num?)?.toInt() ?? 1,
        seq: (m['seq'] as num?)?.toInt() ?? 0,
        fileId: m['fileId'] as String?,
        fileName: m['fileName'] as String?,
        fileSize: (m['fileSize'] as num?)?.toInt(),
        mime: m['mime'] as String?,
        sha256: m['sha256'] as String?,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        replyName: m['replyName'] as String?,
        replyExcerpt: m['replyExcerpt'] as String?,
        recalled: (m['recalled'] as bool?) ?? false,
        senderName: m['senderName'] as String?,
      );

  /// 老版本把语音当成文件存过（收端只认扩展名才能还原），读盘时顺手纠正：
  /// 语音气泡和文件气泡是完全不同的两块界面，历史记录也得对。
  static MessageKind _kindOf(Map<String, dynamic> m) {
    final stored = MessageKind.values.firstWhere(
      (k) => k.name == m['kind'],
      orElse: () => MessageKind.text,
    );
    if (stored != MessageKind.file) return stored;
    final name = ((m['fileName'] as String?) ?? '').toLowerCase();
    final mime = ((m['mime'] as String?) ?? '').toLowerCase();
    if (name.endsWith('.ogg') ||
        name.endsWith('.oga') ||
        name.endsWith('.wav') ||
        name.endsWith('.m4a') ||
        name.endsWith('.mp4') ||
        name.endsWith('.aac') ||
        mime.startsWith('audio/') ||
        mime.contains('ogg') ||
        mime.contains('m4a') ||
        mime.contains('mp4')) {
      return MessageKind.audio;
    }
    return stored;
  }
}
