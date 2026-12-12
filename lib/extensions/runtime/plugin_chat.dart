import 'dart:async';

/// 扩展看到的「当前会话」通道。
///
/// 原来这套代码是直接绑在 luaness 自己的加密分片存储上的；本项目（yu.ai）
/// 的会话在 Hive 里、由 [SessionController] 管，所以这里改成注入三个回调：
/// 拿当前会话 id、读最近若干条、追加一条。运行时（jsvm）只认这个接口，
/// 不关心底下是谁存的。
class PluginChatMessage {
  const PluginChatMessage({
    required this.role,
    required this.content,
    required this.ts,
  });

  final String role;
  final String content;
  final int ts;
}

class PluginChatAccess {
  PluginChatAccess({
    required this.sessionIdOf,
    required this.loadRecent,
    required this.appendMessage,
  });

  /// 当前打开的会话 id；没有打开的会话时返回空串。
  final String Function() sessionIdOf;

  /// 读取该会话最近 limit 条消息（按时间正序）。
  final Future<List<PluginChatMessage>> Function(int limit) loadRecent;

  /// 以助手身份追加一条消息，返回是否写入成功。
  final Future<bool> Function(String role, String content) appendMessage;

  /// 写入成功后通知界面刷新，参数是会话 id。
  void Function(String sessionId)? onChanged;

  String get sessionId => sessionIdOf();

  Future<List<PluginChatMessage>> recent({int limit = 50}) async {
    final id = sessionId;
    if (id.isEmpty) return const [];
    try {
      final all = await loadRecent(limit);
      if (all.length <= limit) return all;
      return all.sublist(all.length - limit);
    } catch (_) {
      return const [];
    }
  }

  Future<bool> append({required String role, required String content}) async {
    final id = sessionId;
    if (id.isEmpty) return false;
    final safeRole = role == 'system' ? 'system' : 'assistant';
    final ok = await appendMessage(safeRole, content);
    if (ok) onChanged?.call(id);
    return ok;
  }
}

/// 扩展在运行期注入的系统提示词。
///
/// 与 `plugin.json` 里静态声明的 `prompt` 段并存：静态段是「装了就有」的
/// 人设，这里按插件 id 只保留最后一条，插件可以随时换掉或清空。
class RuntimePromptStore {
  final Map<String, String> _byPlugin = {};

  bool get isEmpty => _byPlugin.isEmpty;

  void set(String pluginId, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      _byPlugin.remove(pluginId);
      return;
    }
    _byPlugin[pluginId] = trimmed;
  }

  void clear(String pluginId) => _byPlugin.remove(pluginId);

  String compose() {
    if (_byPlugin.isEmpty) return '';
    final keys = _byPlugin.keys.toList()..sort();
    return [for (final k in keys) _byPlugin[k]!].join('\n\n');
  }
}
