import 'package:flutter/material.dart';

import 'tg_theme.dart';

/// 语义化调色板：统一由 [TgPalette] 派生，页面只认语义名，不写死颜色。
///
/// 之所以保留这一层：设置页、收藏、记忆等二级页面用语义名书写，
/// 换肤时只改 [TgPalette] 一处即可。
class AppPalette {
  const AppPalette({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.primary,
    required this.primarySoft,
    required this.onPrimary,
    required this.bubbleUser,
    required this.bubbleUserText,
    required this.bubbleAi,
    required this.bubbleAiText,
    required this.danger,
    required this.success,
  });

  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color primary;
  final Color primarySoft;
  final Color onPrimary;
  final Color bubbleUser;
  final Color bubbleUserText;
  final Color bubbleAi;
  final Color bubbleAiText;
  final Color danger;
  final Color success;

  factory AppPalette.from(TgPalette t) => AppPalette(
        bg: t.background,
        surface: t.surface,
        surfaceAlt: t.searchField,
        border: t.divider,
        borderStrong: t.isDark ? const Color(0xFF2B3644) : const Color(0xFFD9D9D9),
        textPrimary: t.primaryText,
        textSecondary: t.secondaryText,
        textTertiary: t.secondaryText,
        primary: t.accent,
        primarySoft: t.accentSoft,
        onPrimary: Colors.white,
        bubbleUser: t.outBubble,
        bubbleUserText: t.outBubbleText,
        bubbleAi: t.inBubble,
        bubbleAiText: t.inBubbleText,
        danger: t.danger,
        success: t.success,
      );

  static AppPalette get light => AppPalette.from(TgPalette.light);
  static AppPalette get dark => AppPalette.from(TgPalette.dark);
}

extension PaletteContext on BuildContext {
  AppPalette get pal => AppPalette.from(TgTheme.of(this));
  bool get isDark => TgTheme.of(this).isDark;
}

/// 圆角令牌
class AppRadius {
  AppRadius._();
  static const double chip = 10;
  static const double field = 12;
  static const double card = 14;
  static const double sheet = 16;
  static const double nav = 0;
  static const double pill = 999;
}

/// 间距令牌
class AppSpace {
  AppSpace._();
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
}

/// 动效令牌
class AppMotion {
  AppMotion._();
  static const Duration fast = TgMotion.fast;
  static const Duration normal = TgMotion.normal;
  static const Duration slow = TgMotion.slow;
  static const Curve curve = TgMotion.curve;
  static const Curve spring = TgMotion.spring;
}
