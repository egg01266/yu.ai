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

  // 先建对象、再读登录态：本地库要按账号分片，必须知道当前是谁。
  final store = ChatStore();
  final favorites = FavoritesStore();
  final im = ImClient(
    store: store,
    onTrustCertificate: askCertificateTrust,
  );
  await im.init();

  final uid = im.account.uid;
  if (uid.isNotEmpty) {
    await AppDatabase.instance.switchAccount(uid);
    store.selfUid = uid;
  }
  await store.load();

  final outbox = Outbox(im: im, store: store);
  await outbox.restore();
  await favorites.load();

  // 登录成功后切分区：换库 + 重载消息/收藏/待发，账号之间不串数据。
  im.onAccountActivated = (nextUid) async {
    await AppDatabase.instance.switchAccount(nextUid);
    store.selfUid = nextUid;
    await store.reload();
    await favorites.load();
    await outbox.reload();
  };

  im.attachLifecycle();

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
