import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';

/// 统一状态栏 / 导航栏样式：透明状态栏 + 导航栏跟随页面底色，
/// 避免底部露出一条系统默认白色。
class SystemBars extends StatelessWidget {
  final Widget child;
  const SystemBars({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final dark = context.isDark;
    final iconBrightness = dark ? Brightness.light : Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: pal.bg,
        systemNavigationBarDividerColor: pal.bg,
        systemNavigationBarIconBrightness: iconBrightness,
        systemNavigationBarContrastEnforced: false,
        systemStatusBarContrastEnforced: false,
      ),
      child: child,
    );
  }
}
