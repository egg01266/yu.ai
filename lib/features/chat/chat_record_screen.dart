import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ui/app_colors.dart';
import '../../core/ui/system_toast.dart';
import '../../models/chat_role.dart';

/// 全屏阅读页：两条用途共用一套壳子。
///
/// 1. 长消息的「查看全文」（纯文本）；
/// 2. 合并转发出来的「聊天记录」卡片点开后的完整对话。
class ChatRecordScreen extends StatelessWidget {
  final String title;

  /// 纯文本模式；非空时忽略 [items]。
  final String? text;

  /// 聊天记录模式：每条形如 {role, content, time}。
  final List<Map<String, dynamic>> items;

  const ChatRecordScreen.text({
    super.key,
    required this.title,
    required String this.text,
  }) : items = const [];

  const ChatRecordScreen.record({
    super.key,
    required this.title,
    required this.items,
  }) : text = null;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final body = text;
    return Scaffold(
      backgroundColor: pal.bg,
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: '复制',
            icon: const Icon(Icons.copy_all_outlined, size: 20),
            onPressed: () async {
              final content = body ??
                  items
                      .map((e) =>
                          '${e['role'] == ChatRole.user.code ? '我' : '对方'}：${e['content']}')
                      .join('\n\n');
              await Clipboard.setData(ClipboardData(text: content));
              if (context.mounted) await SystemToast.show(context, '已复制');
            },
          ),
        ],
      ),
      body: body != null
          ? SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 40),
              child: SelectableText(
                body,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.55,
                  color: pal.textPrimary,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (_, i) {
                final m = items[i];
                final mine = m['role'] == ChatRole.user.code;
                final time = DateTime.fromMillisecondsSinceEpoch(
                  (m['time'] as num? ?? 0).toInt(),
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 46,
                      child: Text(
                        mine ? '我' : '对方',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: pal.textTertiary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (m['content'] ?? '').toString(),
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.5,
                              color: pal.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${time.hour.toString().padLeft(2, '0')}:'
                            '${time.minute.toString().padLeft(2, '0')}',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: pal.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
