import '../../models/chat_message.dart';
import '../../models/chat_role.dart';

/// 上下文装配策略。
enum ContextStrategy {
  full('full', '完整上下文', '把窗口内的消息全部发给模型'),
  partial('partial', '仅最近若干条', '按轮数截断，只发最近几轮'),
  noLastUserWithAnchor(
      'no_lastuser_with_anchor', '去掉末条用户消息（保留锚点）', '末条用户消息已作为本轮输入，历史里不再重复'),
  noLastUserNoAnchor(
      'no_lastuser_no_anchor', '去掉末条用户消息与锚点', '同时去掉最后一条助手回复，减少复读'),
  latestOnly('latest_only', '仅系统提示 + 最新消息', '适合短问答，最省 token');

  const ContextStrategy(this.key, this.label, this.desc);

  final String key;
  final String label;
  final String desc;

  static ContextStrategy fromKey(String? key) =>
      values.firstWhere((e) => e.key == key, orElse: () => full);
}

/// 上下文装配：system(人设) → 历史窗口 → 本轮输入。
///
/// 锚点 = 最后一条助手回复；[limit] <= 0 表示不限条数。
class ContextAssembler {
  static List<ChatMessage> assemble({
    required List<ChatMessage> history,
    required int limit,
    required ContextStrategy strategy,
    ChatMessage? latestUser,
  }) {
    if (strategy == ContextStrategy.latestOnly) {
      return [if (latestUser != null) latestUser];
    }

    final window = limit <= 0
        ? List<ChatMessage>.from(history)
        : history.sublist(limit >= history.length ? 0 : history.length - limit);
    final list = List<ChatMessage>.from(window);

    if (strategy == ContextStrategy.noLastUserWithAnchor ||
        strategy == ContextStrategy.noLastUserNoAnchor) {
      _removeLastWhere(list, (m) => m.role == ChatRole.user);
      if (strategy == ContextStrategy.noLastUserNoAnchor) {
        _removeLastWhere(list, (m) => m.role == ChatRole.assistant);
      }
    }
    if (latestUser != null) list.add(latestUser);
    return list;
  }

  static void _removeLastWhere(
    List<ChatMessage> list,
    bool Function(ChatMessage) test,
  ) {
    for (var i = list.length - 1; i >= 0; i--) {
      if (test(list[i])) {
        list.removeAt(i);
        return;
      }
    }
  }

  /// 兼容模式：把除首条外的 system 消息降级成 user，缓解平台只允许一条 system。
  static List<Map<String, String>> toRequestPayload(
    List<ChatMessage> messages, {
    required bool compatibilityMode,
    bool convertTopSystem = false,
  }) {
    final out = <Map<String, String>>[];
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      var role = m.role.code;
      if (compatibilityMode && role == 'system') {
        final isTop = i == 0;
        if (!isTop || convertTopSystem) role = 'user';
      }
      if (role == 'tool') role = 'user';
      out.add({'role': role, 'content': m.content});
    }
    return out;
  }
}
