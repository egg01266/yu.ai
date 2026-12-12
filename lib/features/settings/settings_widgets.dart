import 'package:flutter/material.dart';

import '../../core/ui/tg_theme.dart';

/// 一张分组卡片（标题 + 圆角卡片 + 子行）。
class SettingCard extends StatelessWidget {
  final String? title;
  final List<Widget> children;

  const SettingCard({super.key, this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
              child: Text(
                title!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: p.accent,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          Card(
            child: Column(children: children),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final Widget child;
  const _Row(this.child);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: child,
      );
}

/// 开关行。
class SwitchRow extends StatelessWidget {
  final String title;
  final String? desc;
  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  const SwitchRow({
    super.key,
    required this.title,
    this.desc,
    required this.value,
    this.enabled = true,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return _Row(
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: t.textTheme.bodyLarge?.copyWith(
                    color: enabled ? null : t.disabledColor,
                    fontSize: 15,
                  ),
                ),
                if (desc != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      desc!,
                      style: t.textTheme.bodySmall?.copyWith(
                        color: t.colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: value,
            onChanged: enabled && onChanged != null ? onChanged : null,
          ),
        ],
      ),
    );
  }
}

/// 可点进去的导航行。
class NavRow extends StatelessWidget {
  final String title;
  final String? desc;
  final String? trailing;
  final IconData icon;
  final VoidCallback? onTap;

  const NavRow({
    super.key,
    required this.title,
    this.desc,
    this.trailing,
    this.icon = Icons.tune,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = TgTheme.of(context);
    return InkWell(
      onTap: onTap,
      child: _Row(
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 19, color: p.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.textTheme.bodyLarge?.copyWith(fontSize: 15.5)),
                  if (desc != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        desc!,
                        style: t.textTheme.bodySmall?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(
                  trailing!,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: t.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            Icon(Icons.chevron_right,
                size: 20, color: t.colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// 文本输入行。
class TextRow extends StatefulWidget {
  final String title;
  final String keyName;
  final String initial;
  final String? hint;
  final bool obscure;
  final int maxLines;
  final bool enabled;
  final ValueChanged<String> onChanged;

  const TextRow({
    super.key,
    required this.title,
    required this.keyName,
    required this.initial,
    required this.onChanged,
    this.hint,
    this.obscure = false,
    this.maxLines = 1,
    this.enabled = true,
  });

  @override
  State<TextRow> createState() => _TextRowState();
}

class _TextRowState extends State<TextRow> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);
  bool _hidden = true;

  @override
  void didUpdateWidget(covariant TextRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyName != widget.keyName) {
      _c.text = widget.initial;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, style: t.textTheme.bodyLarge?.copyWith(fontSize: 15)),
          const SizedBox(height: 6),
          TextField(
            controller: _c,
            enabled: widget.enabled,
            obscureText: widget.obscure && _hidden,
            maxLines: widget.obscure ? 1 : widget.maxLines,
            minLines: 1,
            style: t.textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: widget.hint,
              isDense: true,
              suffixIcon: widget.obscure
                  ? IconButton(
                      icon: Icon(
                        _hidden ? Icons.visibility_off : Icons.visibility,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    )
                  : null,
            ),
            onChanged: widget.onChanged,
          ),
        ],
      ),
    );
  }
}

/// 下拉选择行。
class DropdownRow<T> extends StatelessWidget {
  final String title;
  final T value;
  final List<MapEntry<T, String>> items;
  final ValueChanged<T> onChanged;

  const DropdownRow({
    super.key,
    required this.title,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return _Row(
      Row(
        children: [
          Expanded(child: Text(title, style: t.textTheme.bodyLarge?.copyWith(fontSize: 15))),
          DropdownButton<T>(
            value: items.any((e) => e.key == value) ? value : items.first.key,
            underline: const SizedBox.shrink(),
            borderRadius: BorderRadius.circular(14),
            items: [
              for (final e in items)
                DropdownMenuItem<T>(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ],
      ),
    );
  }
}

/// 数值滑块行。
class SliderRow extends StatelessWidget {
  final String title;
  final String? desc;
  final double min;
  final double max;
  final int value;
  final String unit;
  final ValueChanged<int> onChanged;

  const SliderRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.desc,
    this.min = 0,
    this.max = 60,
    this.unit = '',
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final v = value.toDouble().clamp(min, max);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: t.textTheme.bodyLarge?.copyWith(fontSize: 15)),
              ),
              Text(
                '$value$unit',
                style: t.textTheme.bodySmall
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          if (desc != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                desc!,
                style: t.textTheme.bodySmall
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ),
          Slider(
            value: v,
            min: min,
            max: max,
            divisions: (max - min).round(),
            onChanged: (x) => onChanged(x.round()),
          ),
        ],
      ),
    );
  }
}

/// 分组之间的说明文字。
class HintText extends StatelessWidget {
  final String text;
  const HintText(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Text(
        text,
        style: t.textTheme.bodySmall?.copyWith(
          color: t.colorScheme.onSurfaceVariant,
          height: 1.45,
        ),
      ),
    );
  }
}

/// 段落分隔线（缩进与图标对齐）。
class SettingDivider extends StatelessWidget {
  const SettingDivider({super.key});

  @override
  Widget build(BuildContext context) =>
      const Divider(height: 1, indent: 60, endIndent: 14);
}
