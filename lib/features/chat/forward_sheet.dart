import 'package:flutter/material.dart';

import '../../core/ui/tg_theme.dart';
import '../../core/ui/tg_widgets.dart';
import '../../models/conversation.dart';

/// 转发结果：目标会话 + 用哪种方式。
class ForwardResult {
  final String targetId;
  final bool merged;

  const ForwardResult({required this.targetId, required this.merged});
}

/// 转发面板：先选「逐条 / 合并」，再点一个目标会话。
Future<ForwardResult?> showForwardSheet(
  BuildContext context, {
  required List<Conversation> conversations,
  required String Function(Conversation) titleOf,
  required String excludeId,
  required int count,
}) {
  var merged = false;
  return showModalBottomSheet<ForwardResult>(
    context: context,
    backgroundColor: context.tg.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) {
      final p = sheetContext.tg;
      final targets = conversations
          .where((c) => c.id != excludeId)
          .toList(growable: false);
      return StatefulBuilder(
        builder: (context, setState) {
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.62,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                    child: Text(
                      '转发 $count 条消息',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.primaryText,
                      ),
                    ),
                  ),
                  SwitchListTile(
                    value: merged,
                    onChanged: (value) => setState(() => merged = value),
                    activeThumbColor: p.accent,
                    title: Text(
                      '合并成一条',
                      style: TextStyle(color: p.primaryText, fontSize: 15),
                    ),
                    subtitle: Text(
                      merged ? '收件人只会看到一条汇总消息' : '按原顺序一条条发过去',
                      style: TextStyle(color: p.secondaryText, fontSize: 12),
                    ),
                  ),
                  Container(height: 0.5, color: p.divider),
                  Expanded(
                    child: targets.isEmpty
                        ? Center(
                            child: Text(
                              '还没有别的会话可以转发',
                              style: TextStyle(
                                color: p.secondaryText,
                                fontSize: 14,
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: targets.length,
                            itemBuilder: (_, i) {
                              final conversation = targets[i];
                              final title = titleOf(conversation);
                              return ListTile(
                                leading: TgAvatar(
                                  name: title,
                                  size: 44,
                                  colorSeed: title.hashCode.abs() % 997,
                                  uid: conversation.peerUid,
                                ),
                                title: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: p.primaryText,
                                    fontSize: 15,
                                  ),
                                ),
                                subtitle: Text(
                                  conversation.isGroup
                                      ? '群聊 · ${conversation.groupId}'
                                      : '私聊',
                                  style: TextStyle(
                                    color: p.secondaryText,
                                    fontSize: 12,
                                  ),
                                ),
                                onTap: () => Navigator.of(context).pop(
                                  ForwardResult(
                                    targetId: conversation.id,
                                    merged: merged,
                                  ),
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
