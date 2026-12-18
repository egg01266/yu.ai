/// OctChat 0.26.3 没有原生的「撤回」与「引用回复」帧，
/// 这里用两条可读的文本约定实现，服务端只当普通文本转发：
///
/// - 撤回：`【撤回】<msg_id>`（整条文本就是这个格式）
/// - 引用：`【回复 名字：摘要】\n正文`
///
/// 约定对所有客户端都是可读的（不支持的老客户端只会看到一行提示文本），
/// 支持约定的客户端会把它们还原成引用块 / 撤回占位。
class TextControl {
  TextControl._();

  static const recallPrefix = '【撤回】';
  static const quotePrefix = '【回复 ';

  /// 允许 `file:<file_id>` 这种附件消息的合成 id。
  static final RegExp _msgIdPattern = RegExp(r'^[A-Za-z0-9_:.\-]{1,120}$');

  // ---------------------------------------------------------------- 撤回

  static String recall(String msgId) => '$recallPrefix$msgId';

  /// 是撤回控制消息时返回被撤回的 `msg_id`。
  static String? parseRecall(String text) {
    final trimmed = text.trim();
    if (!trimmed.startsWith(recallPrefix)) return null;
    final id = trimmed.substring(recallPrefix.length).trim();
    if (id.isEmpty || !_msgIdPattern.hasMatch(id)) return null;
    return id;
  }

  // ---------------------------------------------------------------- 引用

  static String quoteHeader(String name, String excerpt) =>
      '$quotePrefix${_safe(name)}：${_safe(excerpt)}】';

  /// 解析引用头；不是引用消息返回 null。
  static ({String name, String excerpt, String body})? parseQuote(String text) {
    if (!text.startsWith(quotePrefix)) return null;
    final end = text.indexOf('】\n');
    if (end <= 0) return null;
    final inner = text.substring(quotePrefix.length, end);
    final colon = inner.indexOf('：');
    if (colon <= 0) return null;
    final name = inner.substring(0, colon).trim();
    final excerpt = inner.substring(colon + 1).trim();
    if (name.isEmpty || excerpt.isEmpty) return null;
    return (name: name, excerpt: excerpt, body: text.substring(end + 2));
  }

  /// 把任意消息压成一行摘要（引用块里显示的那一行）。
  static String excerptOf(String text, {int max = 80}) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.runes.length <= max) return flat;
    return '${String.fromCharCodes(flat.runes.take(max))}…';
  }

  /// 摘要和名字里不能出现会破坏格式的字符。
  static String _safe(String raw) =>
      raw.replaceAll(RegExp(r'[【】\r\n]'), ' ').trim();
}
