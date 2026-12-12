import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/gateway/lan_gateway.dart';
import 'core/storage/app_database.dart';
import 'core/ui/crash_guard.dart';
import 'extensions/extension_controller.dart';
import 'state/persona_controller.dart';
import 'state/session_controller.dart';
import 'state/settings_controller.dart';
import 'state/usage_store.dart';

Future<void> main() async {
  CrashGuard.install();
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    try {
      await _boot();
    } catch (e, s) {
      // 启动阶段（数据库 / 配置读取）出错时界面还没建起来，单独起一个崩溃页。
      debugPrint('[crash] 启动失败：$e\n$s');
      runApp(const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: CrashPage(
          title: '应用启动失败',
          details: '初始化数据时出错。可以先重载界面，或清除应用数据后再试。',
        ),
      ));
    }
  }, (e, s) => CrashGuard.report(e, s));
}

Future<void> _boot() async {
  await AppDatabase.instance.init();

  final settings = SettingsController();
  final sessions = SessionController();
  final personas = PersonaController();
  await settings.load();
  await sessions.load();
  // 默认不带人设：通讯录一开始是空的，角色由用户新建或从 XML 导入。
  await personas.load();

  final usage = UsageStore();
  await usage.load();

  final extensions = ExtensionController(
    settings: settings,
    sessions: sessions,
  );
  await extensions.load();

  final gateway = LanGateway(settings);
  if (settings.config.gatewayOn) {
    unawaited(gateway.start(port: settings.config.gatewayPort));
  }

  runApp(YuApp(
    settings: settings,
    sessions: sessions,
    personas: personas,
    extensions: extensions,
    usage: usage,
    gateway: gateway,
  ));
}
