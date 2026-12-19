import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/im_client.dart';
import 'tg_theme.dart';

/// 渐变圆形字母头像（用首字母/首两字代替图片）。
class TgAvatar extends StatelessWidget {
  const TgAvatar({
    super.key,
    required this.name,
    this.size = 56,
    this.showOnline = false,
    this.colorSeed,
    this.uid,
  });

  final String name;
  final double size;
  final bool showOnline;
  final int? colorSeed;

  /// 有服务端头像就贴图；传 uid 时自动跟着头像更新。
  final String? uid;

  Uint8List? _image(BuildContext context) {
    final key = uid?.trim() ?? '';
    if (key.isEmpty) return null;
    try {
      return context.watch<ImClient>().avatarFor(key);
    } catch (_) {
      // 没有 Provider 的场景（独立预览）安静退回字母头像。
      return null;
    }
  }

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
    final p = TgTheme.of(context);
    final dot = size * 0.28;
    final colors = _gradients[(colorSeed ?? name.hashCode).abs() % _gradients.length];
    final image = _image(context);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: image == null
                  ? LinearGradient(
                      colors: colors,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              image: image == null
                  ? null
                  : DecorationImage(
                      image: MemoryImage(image),
                      fit: BoxFit.cover,
                    ),
            ),
            child: image == null
                ? Text(
                    _initials,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: size * 0.38,
                      fontWeight: FontWeight.w500,
                      height: 1,
                    ),
                  )
                : null,
          ),
          if (showOnline)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: dot,
                height: dot,
                decoration: BoxDecoration(
                  color: p.success,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.appBar, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 三个跳动的点（正在生成 / 正在输入）。
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, this.size = 5, this.color});

  final double size;
  final Color? color;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    final color = widget.color ?? p.secondaryText;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final t = (_controller.value + i * 0.2) % 1.0;
          final wave = (1 - ((t - 0.5).abs() * 2)).clamp(0.0, 1.0);
          return Padding(
            padding: EdgeInsets.only(right: i == 2 ? 0 : widget.size * 0.9),
            child: Opacity(
              opacity: 0.45 + 0.55 * wave,
              child: Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// 气泡右下角的小三角。
class BubbleTailPainter extends CustomPainter {
  BubbleTailPainter({required this.color, required this.isOut});

  final Color color;
  final bool isOut;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final path = Path();
    if (isOut) {
      path.moveTo(0, 0);
      path.quadraticBezierTo(size.width - 2, size.height * 0.3, size.width, size.height);
      path.lineTo(0, size.height);
    } else {
      path.moveTo(size.width, 0);
      path.quadraticBezierTo(2, size.height * 0.3, 0, size.height);
      path.lineTo(size.width, size.height);
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant BubbleTailPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.isOut != isOut;
}

/// 居中胶囊：日期分隔、系统提示。
class TgChip extends StatelessWidget {
  const TgChip({super.key, required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = TgTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: p.dateChip,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: p.chipText,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 时间格式化（本地化：今天 / 昨天 / 周X / 月日）。
class TgTime {
  TgTime._();

  static const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  static String clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String listTime(DateTime t, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return clock(t);
    if (diff == 1) return '昨天';
    if (diff < 7) return _weekdays[(t.weekday - 1) % 7];
    if (t.year == ref.year) return '${t.month}月${t.day}日';
    return '${t.year}/${t.month}/${t.day}';
  }

  static String dateChip(DateTime t, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    final base = '${t.month}月${t.day}日';
    return t.year == ref.year ? base : '${t.year}年$base';
  }

  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// 语音条上的波形（这里用于「正在生成」的装饰）。
class WaveformPainter extends CustomPainter {
  WaveformPainter({required this.color, required this.seed});

  final Color color;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    const barCount = 28;
    const gap = 1.5;
    final barWidth = (size.width - gap * (barCount - 1)) / barCount;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.8)
      ..strokeWidth = barWidth
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < barCount; i++) {
      final h = 4 + rnd.nextDouble() * (size.height - 4);
      final x = i * (barWidth + gap) + barWidth / 2;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.seed != seed;
}
