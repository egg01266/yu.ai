import '../../models/memory_note.dart';

/// 一条带相关度得分的记忆。
class ScoredMemory {
  final MemoryNote note;

  /// 0 ~ 1，越大越相关。
  final double score;

  const ScoredMemory(this.note, this.score);
}

/// 记忆检索：按本轮输入给记忆库打分（模糊匹配），再按阈值与条数挑出要
/// 提供给模型的记忆。
///
/// 中文没有空格，所以中文按相邻两个字切成片段（“小明天气”→ 小明 / 明天 /
/// 天气），英文按整个单词算；标题和标签命中的权重更高。
class MemoryRetrieval {
  MemoryRetrieval._();

  static const _stop = {
    '的', '了', '是', '我', '你', '他', '她', '它', '吗', '呢', '啊', '吧',
    '呀', '嘛', '哦', '嗯', '和', '与', '及', '或', '在', '有', '不', '就',
    '都', '也', '很', '这', '那', '个', '们', '着', '过', '地', '得', '把',
    '被', '给', '对', '从', '到', '还', '要', '会', '能', '可以', '什么',
    '怎么', '怎样', '为什么', '一下', '一个', '没有', '知道', '觉得', 'the',
    'a', 'an', 'is', 'are', 'i', 'you', 'he', 'she', 'it', 'we', 'to', 'of',
    'and', 'in', 'on', 'for', 'do', 'what', 'how', 'me', 'my',
  };

  /// 把一句话拆成用来匹配的片段。
  static Set<String> terms(String text) {
    final out = <String>{};
    final lower = text.toLowerCase();
    for (final m in RegExp(r'[a-z0-9]+').allMatches(lower)) {
      final w = m.group(0)!;
      if (w.length >= 2 && !_stop.contains(w)) out.add(w);
    }
    for (final m in RegExp(r'[\u4e00-\u9fff]+').allMatches(lower)) {
      final run = m.group(0)!;
      if (run.length == 1) {
        if (!_stop.contains(run)) out.add(run);
        continue;
      }
      for (var i = 0; i + 1 < run.length; i++) {
        final g = run.substring(i, i + 2);
        if (!_stop.contains(g)) out.add(g);
      }
    }
    return out;
  }

  /// 单条记忆相对这批片段的得分（0 ~ 1）。
  static double score(MemoryNote note, Set<String> queryTerms) {
    if (queryTerms.isEmpty) return 0;
    final body = '${note.title}\n${note.title}\n${note.content}\n${note.tags.join(' ')}'
        .toLowerCase();
    if (body.trim().isEmpty) return 0;
    var earned = 0.0;
    var total = 0.0;
    final title = note.title.toLowerCase();
    final tags = note.tags.map((e) => e.toLowerCase()).toSet();
    for (final t in queryTerms) {
      final weight = _weightOf(t);
      total += weight;
      if (!body.contains(t)) continue;
      // 命中标题或标签，说明这条记忆就是讲这件事的。
      if (title.contains(t) || tags.any((g) => g == t || g.contains(t))) {
        earned += weight * 2;
      } else {
        earned += weight;
      }
    }
    if (total == 0) return 0;
    return (earned / total).clamp(0.0, 1.0);
  }

  static double _weightOf(String term) {
    if (term.length == 1) return 0.5;
    if (RegExp(r'^[a-z0-9]+$').hasMatch(term)) return term.length >= 4 ? 1.5 : 1.0;
    return 1.0;
  }

  /// 按阈值挑出相关记忆，得分高的在前。
  ///
  /// [threshold] 是 0 ~ 100 的百分比，[limit] 是最多带几条。
  static List<ScoredMemory> pick(
    List<MemoryNote> all,
    String query, {
    required int threshold,
    required int limit,
  }) {
    final queryTerms = terms(query);
    if (queryTerms.isEmpty || all.isEmpty) return const [];
    final min = (threshold.clamp(0, 100)) / 100;
    final scored = <ScoredMemory>[];
    for (final note in all) {
      final s = score(note, queryTerms);
      if (s >= min) scored.add(ScoredMemory(note, s));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    final n = limit <= 0 ? scored.length : limit;
    return scored.length > n ? scored.sublist(0, n) : scored;
  }

  /// 把记忆拼成放进系统提示词的文本。
  static String toPrompt(Iterable<MemoryNote> notes) {
    final out = StringBuffer();
    var i = 0;
    for (final n in notes) {
      i++;
      final title = n.title.trim();
      final content = n.content.trim();
      final line = content.isEmpty
          ? title
          : (title.isEmpty ? content : '$title：$content');
      if (line.isEmpty) continue;
      out.writeln('$i. $line');
    }
    return out.toString().trimRight();
  }
}
