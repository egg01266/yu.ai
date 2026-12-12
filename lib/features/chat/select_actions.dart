import 'package:flutter/material.dart';

import '../../core/ui/tg_theme.dart';

/// 多选模式下贴在底部的一排操作。
class SelectActions extends StatelessWidget {
  final int count;
  final bool allSelected;
  final VoidCallback onSelectAll;
  final VoidCallback onForward;
  final VoidCallback onCopy;
  final VoidCallback onFavorite;
  final VoidCallback onDelete;

  const SelectActions({
    super.key,
    required this.count,
    required this.allSelected,
    required this.onSelectAll,
    required this.onForward,
    required this.onCopy,
    required this.onFavorite,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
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
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
              child: Row(
                children: [
                  _item(
                    p,
                    icon: allSelected
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                    label: allSelected ? '取消全选' : '全选',
                    onTap: onSelectAll,
                  ),
                  _item(
                    p,
                    icon: Icons.forward_rounded,
                    label: '转发',
                    onTap: enabled ? onForward : null,
                  ),
                  _item(
                    p,
                    icon: Icons.copy_all_outlined,
                    label: '复制',
                    onTap: enabled ? onCopy : null,
                  ),
                  _item(
                    p,
                    icon: Icons.bookmark_border,
                    label: '收藏',
                    onTap: enabled ? onFavorite : null,
                  ),
                  _item(
                    p,
                    icon: Icons.delete_outline,
                    label: '删除',
                    danger: true,
                    onTap: enabled ? onDelete : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(
    TgPalette p, {
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool danger = false,
  }) {
    final color = onTap == null
        ? p.secondaryText.withValues(alpha: 0.4)
        : (danger ? p.danger : p.primaryText);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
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
