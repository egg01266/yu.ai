import 'package:flutter/material.dart';

/// 界面主色调：浅色（白卡片 / 浅绿发出气泡）与深蓝夜间两套。
///
/// 取值参照聊天类 IM 的通行配色（会话行 76dp、气泡 12dp 圆角、在线绿点），
/// 会话/气泡/输入栏的尺寸与间距都按这一套实现。
class TgPalette {
  const TgPalette({
    required this.isDark,
    required this.background,
    required this.chatTop,
    required this.chatBottom,
    required this.appBar,
    required this.surface,
    required this.primaryText,
    required this.secondaryText,
    required this.divider,
    required this.accent,
    required this.accentSoft,
    required this.inBubble,
    required this.outBubble,
    required this.inBubbleText,
    required this.outBubbleText,
    required this.inTime,
    required this.outTime,
    required this.pressedRow,
    required this.inputBackground,
    required this.badge,
    required this.dateChip,
    required this.chipText,
    required this.searchField,
    required this.danger,
    required this.success,
  });

  final bool isDark;
  final Color background;
  final Color chatTop;
  final Color chatBottom;
  final Color appBar;

  /// 卡片 / 分组底色（设置页、我的页用）
  final Color surface;
  final Color primaryText;
  final Color secondaryText;
  final Color divider;
  final Color accent;

  /// 强调色的浅底（图标底板、选中态）
  final Color accentSoft;
  final Color inBubble;
  final Color outBubble;
  final Color inBubbleText;
  final Color outBubbleText;
  final Color inTime;
  final Color outTime;
  final Color pressedRow;
  final Color inputBackground;
  final Color badge;
  final Color dateChip;
  final Color chipText;
  final Color searchField;
  final Color danger;
  final Color success;

  static const TgPalette light = TgPalette(
    isDark: false,
    background: Color(0xFFFFFFFF),
    chatTop: Color(0xFFE8EEF1),
    chatBottom: Color(0xFFD2DEE2),
    appBar: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    primaryText: Color(0xFF000000),
    secondaryText: Color(0xFF8A8A8E),
    divider: Color(0xFFE8E8E8),
    accent: Color(0xFF3390EC),
    accentSoft: Color(0xFFE7F1FD),
    inBubble: Color(0xFFFFFFFF),
    outBubble: Color(0xFFEFFDDE),
    inBubbleText: Color(0xFF000000),
    outBubbleText: Color(0xFF000000),
    inTime: Color(0xFFA1A1A1),
    outTime: Color(0xFF62A03F),
    pressedRow: Color(0xFFF1F4F6),
    inputBackground: Color(0xFFFFFFFF),
    badge: Color(0xFF3390EC),
    dateChip: Color(0xCCFFFFFF),
    chipText: Color(0xFF6D6D72),
    searchField: Color(0xFFF1F1F1),
    danger: Color(0xFFE5484D),
    success: Color(0xFF4CAF50),
  );

  static const TgPalette dark = TgPalette(
    isDark: true,
    background: Color(0xFF17212B),
    chatTop: Color(0xFF0E1621),
    chatBottom: Color(0xFF132433),
    appBar: Color(0xFF17212B),
    surface: Color(0xFF17212B),
    primaryText: Color(0xFFFFFFFF),
    secondaryText: Color(0xFF7D8E9E),
    divider: Color(0xFF101921),
    accent: Color(0xFF5288C1),
    accentSoft: Color(0xFF1E3245),
    inBubble: Color(0xFF182533),
    outBubble: Color(0xFF2B5278),
    inBubbleText: Color(0xFFFFFFFF),
    outBubbleText: Color(0xFFFFFFFF),
    inTime: Color(0xFF7D8E9E),
    outTime: Color(0xFF7DA8D3),
    pressedRow: Color(0xFF202B36),
    inputBackground: Color(0xFF17212B),
    badge: Color(0xFF5288C1),
    dateChip: Color(0xCC17212B),
    chipText: Color(0xFFB7C4CF),
    searchField: Color(0xFF242F3D),
    danger: Color(0xFFFF5F61),
    success: Color(0xFF52B788),
  );
}

/// 把调色板下发到任意层级（含 push 出来的路由）。
class TgTheme extends InheritedWidget {
  const TgTheme({super.key, required this.palette, required super.child});

  final TgPalette palette;

  static TgPalette of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TgTheme>();
    return scope?.palette ?? TgPalette.light;
  }

  @override
  bool updateShouldNotify(TgTheme oldWidget) => oldWidget.palette != palette;
}

extension TgContext on BuildContext {
  TgPalette get tg => TgTheme.of(this);
}

/// 常用尺寸，避免各页面各写一套魔法数。
class TgSize {  TgSize._();
  static const double rowHeight = 76;
  static const double avatar = 56;
  static const double bubbleRadius = 12;
  static const double tailWidth = 8;
  static const double tailHeight = 11;
  static const double maxBubbleFactor = 0.78;
}

class TgMotion {
  TgMotion._();
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 320);
  static const Curve curve = Curves.easeOutCubic;
  static const Curve spring = Curves.easeOutBack;
}
