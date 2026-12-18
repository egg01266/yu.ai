import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/ui/crash_guard.dart';
import 'core/ui/system_bars.dart';
import 'core/ui/tg_app_theme.dart';
import 'core/ui/tg_theme.dart';
import 'features/main/main_shell.dart';
import 'state/chat_store.dart';
import 'state/settings_controller.dart';

/// 应用根组件。
class ImApp extends StatelessWidget {
  final SettingsController settings;
  final ChatStore store;

  const ImApp({
    super.key,
    required this.settings,
    required this.store,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
      ],
      // 崩溃页点「重载界面」时整棵树重建，回到初始页面。
      child: Consumer<SettingsController>(
        builder: (context, s, _) => ValueListenableBuilder<int>(
          valueListenable: CrashGuard.epoch,
          builder: (_, epoch, __) => MaterialApp(
            key: ValueKey('app-$epoch'),
            navigatorKey: CrashGuard.navigatorKey,
            title: 'yu.ai',
            debugShowCheckedModeBanner: false,
            theme: TgAppTheme.light(),
            darkTheme: TgAppTheme.dark(),
            themeMode: s.themeMode,
            // 把当前明暗对应的调色板下发给所有路由（含 push 出来的页面）。
            builder: (context, child) {
              final isDark = Theme.of(context).brightness == Brightness.dark;
              return TgTheme(
                palette: isDark ? TgPalette.dark : TgPalette.light,
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: const SystemBars(child: MainShell()),
          ),
        ),
      ),
    );
  }
}
