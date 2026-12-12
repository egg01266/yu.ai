import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/gateway/lan_gateway.dart';
import 'core/ui/crash_guard.dart';
import 'core/ui/system_bars.dart';
import 'core/ui/tg_app_theme.dart';
import 'core/ui/tg_theme.dart';
import 'features/main/main_shell.dart';
import 'extensions/extension_controller.dart';
import 'state/persona_controller.dart';
import 'state/session_controller.dart';
import 'state/settings_controller.dart';
import 'state/usage_store.dart';

class YuApp extends StatelessWidget {
  final SettingsController settings;
  final SessionController sessions;
  final PersonaController personas;
  final ExtensionController extensions;
  final UsageStore usage;
  final LanGateway gateway;

  const YuApp({
    super.key,
    required this.settings,
    required this.sessions,
    required this.personas,
    required this.extensions,
    required this.usage,
    required this.gateway,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: sessions),
        ChangeNotifierProvider.value(value: personas),
        ChangeNotifierProvider.value(value: extensions),
        ChangeNotifierProvider.value(value: usage),
        ChangeNotifierProvider.value(value: gateway),
      ],
      // 崩溃页点「重载界面」时整棵树重建，回到初始页面。
      child: ValueListenableBuilder<int>(
        valueListenable: CrashGuard.epoch,
        builder: (_, epoch, __) => MaterialApp(
          key: ValueKey('app-$epoch'),
          navigatorKey: CrashGuard.navigatorKey,
          title: 'yu.ai',
          debugShowCheckedModeBanner: false,
          theme: TgAppTheme.light(),
          darkTheme: TgAppTheme.dark(),
          themeMode: ThemeMode.system,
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
    );
  }
}
