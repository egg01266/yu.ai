import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ui/system_toast.dart';
import '../../core/ui/tg_theme.dart';
import '../../models/persona.dart';
import '../../state/persona_controller.dart';

/// 新建 / 编辑一个角色（人设）。
class PersonaEditorPage extends StatefulWidget {
  const PersonaEditorPage({super.key, this.persona});

  /// 为空表示新建。
  final Persona? persona;

  @override
  State<PersonaEditorPage> createState() => _PersonaEditorPageState();
}

class _PersonaEditorPageState extends State<PersonaEditorPage> {
  late final TextEditingController _name;
  late final TextEditingController _tagline;
  late final TextEditingController _prompt;
  late final TextEditingController _greeting;
  late int _colorSeed;

  bool get _isEdit => widget.persona != null;

  @override
  void initState() {
    super.initState();
    final p = widget.persona;
    _name = TextEditingController(text: p?.name ?? '');
    _tagline = TextEditingController(text: p?.tagline ?? '');
    _prompt = TextEditingController(text: p?.prompt ?? '');
    _greeting = TextEditingController(text: p?.greeting ?? '');
    _colorSeed = p?.colorSeed ?? DateTime.now().millisecondsSinceEpoch % 6;
  }

  @override
  void dispose() {
    _name.dispose();
    _tagline.dispose();
    _prompt.dispose();
    _greeting.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final controller = context.read<PersonaController>();
    final name = _name.text.trim();
    if (name.isEmpty) {
      await SystemToast.show(context, '先给角色起个名字');
      return;
    }
    if (_prompt.text.trim().isEmpty) {
      await SystemToast.show(context, '写点人设设定，模型才知道怎么演');
      return;
    }

    if (_isEdit) {
      final p = widget.persona!;
      p.name = name;
      p.tagline = _tagline.text.trim();
      p.prompt = _prompt.text.trim();
      p.greeting = _greeting.text.trim();
      p.colorSeed = _colorSeed;
      await controller.update(p);
    } else {
      await controller.create(
        name: name,
        tagline: _tagline.text.trim(),
        prompt: _prompt.text.trim(),
        greeting: _greeting.text.trim(),
        colorSeed: _colorSeed,
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final p = widget.persona!;
    final p2 = context.tg;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除角色'),
        content: Text('「${p.name}」的人设会被删除，已有的聊天记录会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: p2.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<PersonaController>().delete(p.id);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.tg;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: Text(_isEdit ? '编辑角色' : '新建角色'),
        actions: [
          TextButton(
            onPressed: _save,
            child: Text(
              '保存',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: p.accent,
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _avatarPreview(p),
          const SizedBox(height: 18),
          _field(
            label: '角色名称',
            child: _input(
              controller: _name,
              hint: '例如：小柚',
              maxLines: 1,
            ),
          ),
          const SizedBox(height: 14),
          _field(
            label: '一句话简介',
            child: _input(
              controller: _tagline,
              hint: '显示在通讯录列表里，例如：温柔耐心的树洞',
              maxLines: 1,
            ),
          ),
          const SizedBox(height: 14),
          _field(
            label: '人设设定',
            hint: '给模型看的设定：身份、性格、说话方式、边界。每次对话都会带上。',
            child: _input(
              controller: _prompt,
              hint: '你是一个叫小柚的女生，性格温柔……',
              maxLines: 8,
            ),
          ),
          const SizedBox(height: 14),
          _field(
            label: '开场白（可选）',
            hint: '新建对话时由角色先说的第一句话。',
            child: _input(
              controller: _greeting,
              hint: '我在的，今天想聊点什么？',
              maxLines: 3,
            ),
          ),
          const SizedBox(height: 22),
          _colorRow(p),
          if (_isEdit) ...[
            const SizedBox(height: 26),
            TextButton.icon(
              onPressed: _delete,
              style: TextButton.styleFrom(
                foregroundColor: p.danger,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              icon: const Icon(Icons.delete_outline, size: 20),
              label: const Text('删除这个角色'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _avatarPreview(TgPalette p) {
    return Center(
      child: Column(
        children: [
          AnimatedBuilder(
            animation: _name,
            builder: (_, __) => _Avatar(
              name: _name.text.trim().isEmpty ? '新角色' : _name.text.trim(),
              seed: _colorSeed,
              size: 72,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '头像按名字首字生成，配色可换',
            style: TextStyle(fontSize: 12, color: p.secondaryText),
          ),
        ],
      ),
    );
  }

  Widget _colorRow(TgPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '头像配色',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: p.secondaryText,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: List.generate(6, (i) {
            final selected = i == _colorSeed;
            return Padding(
              padding: const EdgeInsets.only(right: 12),
              child: GestureDetector(
                onTap: () => setState(() => _colorSeed = i),
                child: AnimatedContainer(
                  duration: TgMotion.fast,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? p.accent : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: _Avatar(
                    name: _name.text.trim().isEmpty ? '新' : _name.text.trim(),
                    seed: i,
                    size: 34,
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }

  Widget _field({required String label, Widget? child, String? hint}) {
    final p = context.tg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: p.secondaryText,
          ),
        ),
        if (hint != null) ...[
          const SizedBox(height: 4),
          Text(hint, style: TextStyle(fontSize: 11.5, color: p.secondaryText, height: 1.4)),
        ],
        const SizedBox(height: 8),
        if (child != null) child,
      ],
    );
  }

  Widget _input({
    required TextEditingController controller,
    required String hint,
    int maxLines = 1,
  }) {
    final p = context.tg;
    return TextField(
      controller: controller,
      maxLines: maxLines,
      minLines: maxLines > 1 ? maxLines : 1,
      style: TextStyle(fontSize: 15, color: p.primaryText, height: 1.45),
      cursorColor: p.accent,
      textAlignVertical: TextAlignVertical.top,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(fontSize: 14.5, color: p.secondaryText),
        filled: true,
        fillColor: p.searchField,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.accent, width: 1.4),
        ),
      ),
    );
  }
}

/// 复用 Telegram 风格的渐变字母头像（与 TgAvatar 同一套配色）。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.seed, this.size = 56});

  final String name;
  final int seed;
  final double size;

  static const _gradients = <List<Color>>[
    [Color(0xFFFF8850), Color(0xFFFF5E3A)],
    [Color(0xFF7B68EE), Color(0xFF5F5FD4)],
    [Color(0xFF3CA55C), Color(0xFF2E9E6B)],
    [Color(0xFF59B7E0), Color(0xFF3A8BC2)],
    [Color(0xFFE0648E), Color(0xFFC94A7B)],
    [Color(0xFFF0A04B), Color(0xFFD9803C)],
  ];

  String get _initials {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final runes = trimmed.runes.toList();
    final take = runes.length >= 2 ? 2 : 1;
    return String.fromCharCodes(runes.take(take)).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _gradients[seed % _gradients.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Text(
        _initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.36,
          fontWeight: FontWeight.w500,
          height: 1,
        ),
      ),
    );
  }
}
