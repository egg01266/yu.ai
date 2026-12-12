import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/memory/memory_retrieval.dart';
import '../../core/ui/app_colors.dart';
import '../../models/memory_note.dart';
import '../../state/session_controller.dart';
import '../../state/settings_controller.dart';
import '../settings/settings_pages.dart';

class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key});

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final all = context.watch<SessionController>().memories;
    final cfg = context.watch<SettingsController>().config;
    final q = _query.trim();
    // 搜索时按模糊匹配打分排序，并在每条后面标出相关度。
    final list = q.isEmpty
        ? all
            .map((m) => (m, 1.0))
            .toList()
        : (MemoryRetrieval.pick(all, q, threshold: 0, limit: 0)
            .map((e) => (e.note, e.score))
            .toList());

    return Scaffold(
      appBar: AppBar(title: const Text('记忆')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openEditor(context, null),
        child: const Icon(Icons.add_rounded, size: 26),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Material(
              color: pal.surfaceAlt,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const ReplySendPage(),
                )),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  child: Row(
                    children: [
                      Icon(Icons.settings_suggest_outlined,
                          size: 18, color: pal.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '聊天时：${cfg.memoryModeLabel}'
                          '${cfg.memoryMode == 'fuzzy' ? '（门槛 ${cfg.memoryScore}%，最多 ${cfg.memoryLimit} 条）' : ''}',
                          style: TextStyle(fontSize: 13, color: pal.textSecondary),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: pal.textTertiary),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _searchCtrl,
              style: TextStyle(fontSize: 14, color: pal.textPrimary),
              decoration: InputDecoration(
                hintText: '搜索记忆',
                prefixIcon:
                    Icon(Icons.search_rounded, size: 20, color: pal.textTertiary),
                suffixText: q.isEmpty ? null : '${list.length} 条',
                suffixStyle: TextStyle(fontSize: 12, color: pal.textTertiary),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          q.isEmpty
                              ? Icons.psychology_alt_outlined
                              : Icons.search_off_rounded,
                          size: 44,
                          color: pal.borderStrong,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          q.isEmpty ? '暂无记忆条目' : '没有匹配的记忆',
                          style: TextStyle(fontSize: 14, color: pal.textTertiary),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    itemCount: list.length,
                    itemBuilder: (_, i) => _MemoryCard(
                      note: list[i].$1,
                      // 没在搜索时不显示相关度。
                      score: q.isEmpty ? null : list[i].$2,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _MemoryCard extends StatelessWidget {
  final MemoryNote note;

  /// 搜索时的模糊匹配得分（0 ~ 1），不在搜索时为 null。
  final double? score;
  const _MemoryCard({required this.note, this.score});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: pal.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: () => _openEditor(context, note),
          onLongPress: () => _openRowMenu(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (score != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 1, right: 8),
                    child: Text(
                      '${(score! * 100).round()}%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: score! >= 0.5 ? pal.primary : pal.textTertiary,
                      ),
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        note.title.isEmpty ? '未命名' : note.title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: pal.textPrimary,
                        ),
                      ),
                      if (note.content.trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            note.content,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: pal.textSecondary,
                            ),
                          ),
                        ),
                      if (note.tags.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: note.tags
                                .map(
                                  (t) => Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: pal.primarySoft,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      t,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: pal.primary,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.more_horiz_rounded,
                      size: 20, color: pal.textTertiary),
                  onPressed: () => _openRowMenu(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openRowMenu(BuildContext context) {
    final c = context.read<SessionController>();
    final pal = context.pal;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.edit_outlined, color: pal.textPrimary),
                title: const Text('编辑'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _openEditor(context, note);
                },
              ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: pal.danger),
                title: Text('删除', style: TextStyle(color: pal.danger)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  c.deleteMemory(note.id);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _openEditor(BuildContext context, MemoryNote? note) {
  final titleCtrl = TextEditingController(text: note?.title ?? '');
  final contentCtrl = TextEditingController(text: note?.content ?? '');
  showDialog<void>(
    context: context,
    builder: (dlgCtx) {
      final pal = dlgCtx.pal;
      return AlertDialog(
        title: Text(
          note == null ? '新增记忆' : '编辑记忆',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: '标题'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: contentCtrl,
              maxLines: 5,
              minLines: 3,
              decoration: const InputDecoration(labelText: '内容'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: Text('取消', style: TextStyle(color: pal.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(84, 40),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () async {
              final c = context.read<SessionController>();
              final title = titleCtrl.text.trim();
              final content = contentCtrl.text.trim();
              if (note == null) {
                await c.addMemory(title: title, content: content);
              } else {
                await c.updateMemory(note.id, title: title, content: content);
              }
              if (dlgCtx.mounted) Navigator.pop(dlgCtx);
            },
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
}
