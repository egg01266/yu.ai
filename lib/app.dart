import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/ui/crash_guard.dart';
import 'core/ui/system_bars.dart';
import 'core/ui/tg_app_theme.dart';
import 'core/ui/tg_theme.dart';
import 'features/login/login_screen.dart';
import 'features/main/main_shell.dart';
import 'state/chat_store.dart';
import 'state/favorites_store.dart';
import 'state/im_client.dart';
import 'state/outbox.dart';
import 'state/settings_controller.dart';

/// 应用根组件：未登录显示登录页，登录成功进入主框架。
class ImApp extends StatelessWidget {
  final SettingsController settings;
  final ChatStore store;
  final ImClient im;
  final Outbox outbox;
  final FavoritesStore favorites;

  const ImApp({
    super.key,
    required this.settings,
    required this.store,
    required this.im,
    required this.outbox,
    required this.favorites,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: im),
        ChangeNotifierProvider.value(value: outbox),
        ChangeNotifierProvider.value(value: favorites),
      ],
      child: Consumer<SettingsController>(
        builder: (context, s, _) => ValueListenableBuilder<int>(
          valueListenable: CrashGuard.epoch,
          builder: (_, epoch, _) => MaterialApp(
            key: ValueKey('app-$epoch'),
            navigatorKey: CrashGuard.navigatorKey,
            title: 'OctChat Plus',
            debugShowCheckedModeBanner: false,
            theme: TgAppTheme.light(),
            darkTheme: TgAppTheme.dark(),
            themeMode: s.themeMode,
            builder: (context, child) {
              final isDark = Theme.of(context).brightness == Brightness.dark;
              return TgTheme(
                palette: isDark ? TgPalette.dark : TgPalette.light,
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: const SystemBars(child: _Gate()),
          ),
        ),
      ),
    );
  }
}

class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    // 只看「有没有可恢复的登录态」，不看当前是否在线：
    // 重连、切后台被系统掐断 socket 时不能把已登录用户踢回登录页。
    final hasSession = context.select<ImClient, bool>((im) => im.hasSession);
    return hasSession ? const MainShell() : const LoginScreen();
  }
}
