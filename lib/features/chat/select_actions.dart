import 'package:flutter/material.dart';

import '../../core/ui/tg_theme.dart';

/// 多选模式下贴在底部的一排操作。
class SelectActions extends StatelessWidget {
  const SelectActions({
    super.key,
    required this.count,
    required this.hasAttachment,
    required this.onForward,
    required this.onFavorite,
    required this.onCopy,
    required this.onSave,
    required this.onDelete,
  });

  final int count;
  final bool hasAttachment;
  final VoidCallback onForward;
  final VoidCallback onFavorite;
  final VoidCallback onCopy;
  final VoidCallback onSave;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final enabled = count > 0;
    return Container(
      color: p.appBar,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(height: 0.5, color: p.divider),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
              child: Row(
                children: [
                  _Action(
                    icon: Icons.forward_outlined,
                    label: '转发',
                    enabled: enabled,
                    onTap: onForward,
                  ),
                  _Action(
                    icon: Icons.star_border,
                    label: '收藏',
                    enabled: enabled,
                    onTap: onFavorite,
                  ),
                  _Action(
                    icon: Icons.copy_outlined,
                    label: '复制',
                    enabled: enabled,
                    onTap: onCopy,
                  ),
                  _Action(
                    icon: Icons.download_outlined,
                    label: '保存',
                    enabled: enabled && hasAttachment,
                    onTap: onSave,
                  ),
                  _Action(
                    icon: Icons.delete_outline,
                    label: '删除',
                    enabled: enabled,
                    danger: true,
                    onTap: onDelete,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    final color = !enabled
        ? p.secondaryText.withValues(alpha: 0.4)
        : (danger ? p.danger : p.accent);
    return Expanded(
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(fontSize: 11.5, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
