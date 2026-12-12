import 'chat_message.dart';

/// 一个会话（对应原工程的聊天历史 / 运行会话）。
///
/// 消息不再跟着会话一起落盘：元数据存 `sessions` 箱，消息数组存在
/// `session_messages` 箱里（键就是会话 id），这就是原版的「历史分片存储」。
/// 导出时再通过 [toMap] 把两边拼回一个完整 JSON。
class ChatSession {
  final String id;
  String title;
  int createdAtMs;
  int updatedAtMs;
  bool contextOn;
  String summaryScope;
  String personaName;
  /// 绑定的通讯录人设 id；为空表示这是一个普通会话。
  String personaId;
  bool pinned;

  /// 聊天背景图（应用目录里的文件路径），为空用默认背景。
  String bgPath;

  /// 未读消息数。只有不在当前打开的会话里，新消息才累加。
  int unreadCount;

  /// 已撤回的消息 id（留占位，不真删）。
  final Set<String> revokedIds;

  /// 列表页要显示的最后一条消息摘要。会话被「退役」从内存卸载后，
  /// 靠它继续显示预览，不用把整段历史读回来。
  String lastPreview;

  /// 消息条数（同样为了卸载后还能显示）。
  int messageCount;

  List<ChatMessage> messages;

  ChatSession({
    required this.id,
    required this.title,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.contextOn = true,
    this.summaryScope = 'all',
    this.personaName = '',
    this.personaId = '',
    this.pinned = false,
    this.bgPath = '',
    this.unreadCount = 0,
    this.lastPreview = '',
    this.messageCount = 0,
    Set<String>? revokedIds,
    List<ChatMessage>? messages,
  })  : revokedIds = revokedIds ?? <String>{},
        messages = messages ?? [];

  /// 完整导出（含消息）。
  Map<String, dynamic> toMap() => {
        ...toMetaMap(),
        'messages': messages.map((e) => e.toMap()).toList(),
      };

  /// 落盘用的元数据（不含消息）。
  Map<String, dynamic> toMetaMap() => {
        'id': id,
        'title': title,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'contextOn': contextOn,
        'summaryScope': summaryScope,
        'personaName': personaName,
        'personaId': personaId,
        'pinned': pinned,
        'bgPath': bgPath,
        'unreadCount': unreadCount,
        'lastPreview': lastPreview,
        'messageCount': messageCount,
        'revokedIds': revokedIds.toList(),
      };

  factory ChatSession.fromMap(Map<String, dynamic> m) => ChatSession(
        id: m['id'] as String,
        title: m['title'] as String? ?? '新会话',
        createdAtMs: (m['createdAtMs'] as num? ?? 0).toInt(),
        updatedAtMs: (m['updatedAtMs'] as num? ?? 0).toInt(),
        contextOn: m['contextOn'] as bool? ?? true,
        summaryScope: m['summaryScope'] as String? ?? 'all',
        personaName: m['personaName'] as String? ?? '',
        personaId: m['personaId'] as String? ?? '',
        pinned: m['pinned'] as bool? ?? false,
        bgPath: m['bgPath'] as String? ?? '',
        unreadCount: (m['unreadCount'] as num? ?? 0).toInt(),
        lastPreview: m['lastPreview'] as String? ?? '',
        messageCount: (m['messageCount'] as num? ?? 0).toInt(),
        revokedIds: (m['revokedIds'] as List? ?? [])
            .map((e) => e.toString())
            .toSet(),
        messages: (m['messages'] as List? ?? [])
            .map((e) => ChatMessage.fromMap((e as Map).cast<String, dynamic>()))
            .toList(),
      );
}
