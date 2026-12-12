/// 消息角色。
enum ChatRole {
  system,
  user,
  assistant,
  tool;

  String get code {
    switch (this) {
      case ChatRole.system:
        return 'system';
      case ChatRole.user:
        return 'user';
      case ChatRole.assistant:
        return 'assistant';
      case ChatRole.tool:
        return 'tool';
    }
  }

  static ChatRole fromCode(String? code) {
    switch (code) {
      case 'system':
        return ChatRole.system;
      case 'assistant':
        return ChatRole.assistant;
      case 'tool':
        return ChatRole.tool;
      default:
        return ChatRole.user;
    }
  }
}
