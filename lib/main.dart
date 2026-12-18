import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/net/oct_client.dart';
import 'core/storage/app_database.dart';
import 'core/ui/crash_guard.dart';
import 'features/login/cert_trust.dart';
import 'state/chat_store.dart';
import 'state/favorites_store.dart';
import 'state/im_client.dart';
import 'state/outbox.dart';
import 'state/settings_controller.dart';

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
  await settings.load();

  final store = ChatStore();
  await store.load();

  final favorites = FavoritesStore();
  await favorites.load();

  final im = ImClient(
    store: store,
    onTrustCertificate: askCertificateTrust,
  );
  await im.init();
  im.attachLifecycle();

  final outbox = Outbox(im: im, store: store);
  await outbox.restore();

  runApp(ImApp(
    settings: settings,
    store: store,
    im: im,
    outbox: outbox,
    favorites: favorites,
  ));

  // 有 session token 时静默尝试恢复登录；失败就停在登录页。
  if (im.account.canResume) {
    unawaited(_tryResume(im));
  }
}

Future<void> _tryResume(ImClient im) async {
  try {
    await im.resume();
  } on OctProtocolException catch (e) {
    debugPrint('[auth] 自动登录失败：${e.message}');
  } catch (e) {
    debugPrint('[auth] 自动登录失败：$e');
  }
}
