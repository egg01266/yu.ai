/// 一个人设（角色）。通讯录里的「人」就是它。
class Persona {
  final String id;
  String name;
  /// 一句话简介，显示在通讯录副标题和聊天页副标题。
  String tagline;
  /// 人设设定，作为 system 提示词注入每次对话。
  String prompt;
  /// 开场白，新建与会话时作为第一条助手消息落库；可留空。
  String greeting;
  /// 头像渐变色索引（对应 TgAvatar 的 6 套渐变）。
  int colorSeed;
  int createdAtMs;
  int updatedAtMs;

  Persona({
    required this.id,
    required this.name,
    this.tagline = '',
    this.prompt = '',
    this.greeting = '',
    this.colorSeed = 0,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'tagline': tagline,
        'prompt': prompt,
        'greeting': greeting,
        'colorSeed': colorSeed,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
      };

  factory Persona.fromMap(Map<String, dynamic> m) => Persona(
        id: m['id'] as String,
        name: m['name'] as String? ?? '未命名',
        tagline: m['tagline'] as String? ?? '',
        prompt: m['prompt'] as String? ?? '',
        greeting: m['greeting'] as String? ?? '',
        colorSeed: (m['colorSeed'] as num? ?? 0).toInt(),
        createdAtMs: (m['createdAtMs'] as num? ?? 0).toInt(),
        updatedAtMs: (m['updatedAtMs'] as num? ?? 0).toInt(),
      );

  /// 真正发给模型的 system 文本：有人设写人设，再加几句稳定风格约束。
  String get systemPrompt {
    final body = prompt.trim();
    if (body.isEmpty) return '';
    return '你是「$name」。请始终以「$name」的身份、口吻和设定回应，不要跳出角色，也不要提及自己是模型或 AI。\n\n$body';
  }
}
