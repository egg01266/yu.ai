import 'package:flutter/material.dart';

import '../../core/ui/app_colors.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/chat_session.dart';

/// 转发结果：目标会话 + 用哪种方式。
class ForwardResult {
  final String sessionId;
  final bool merged;
  const ForwardResult({required this.sessionId, required this.merged});
}

/// 转发选择面板：先选「逐条 / 合并」，再点目标会话。
Future<ForwardResult?> showForwardSheet(
  BuildContext context, {
  required List<ChatSession> sessions,
  required String excludeId,
  required int count,
}) {
  var merged = false;
  return showModalBottomSheet<ForwardResult>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final pal = ctx.pal;
      final targets =
          sessions.where((s) => s.id != excludeId).toList(growable: false);
      return StatefulBuilder(
        builder: (ctx, setState) {
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.62,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                    child: Text(
                      '转发 $count 条消息',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: pal.surfaceAlt,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          _seg(ctx, '逐条转发', !merged, () {
                            setState(() => merged = false);
                          }),
                          _seg(ctx, '合并为聊天记录', merged, () {
                            setState(() => merged = true);
                          }),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: targets.isEmpty
                        ? Center(
                            child: Text(
                              '还没有别的会话可以转发',
                              style: TextStyle(
                                fontSize: 13,
                                color: pal.textTertiary,
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: targets.length,
                            itemBuilder: (_, i) {
                              final s = targets[i];
                              return ListTile(
                                leading: TgAvatar(
                                  name: s.title,
                                  size: 40,
                                  colorSeed: i,
                                ),
                                title: Text(
                                  s.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  s.lastPreview.isEmpty ? '暂无消息' : s.lastPreview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: pal.textTertiary,
                                  ),
                                ),
                                onTap: () => Navigator.of(ctx).pop(
                                  ForwardResult(sessionId: s.id, merged: merged),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

Widget _seg(BuildContext context, String label, bool selected, VoidCallback onTap) {
  final pal = context.pal;
  return Expanded(
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? pal.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? pal.textPrimary : pal.textTertiary,
          ),
        ),
      ),
    ),
  );
}
