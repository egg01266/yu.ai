import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:aiyu/core/storage/app_database.dart';

void main() {
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('octchat_db_test');
    Hive.init(dir.path);
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
  });

  test('切号后旧的盒子引用仍然可以写（不再 Box has already been closed）', () async {
    final db = AppDatabase.instance;
    await db.switchAccount('uid-a');
    db.messages.put('conv1', <String, dynamic>{'text': 'hi'});
    final stale = db.messages;

    await db.switchAccount('uid-b');
    // 换号前拿到的盒子引用，在换号后依然可写。
    await stale.put('conv1', <String, dynamic>{'text': 'late write'});
    await db.messages.put('conv2', <String, dynamic>{'text': 'b'});

    expect(db.accountKey, 'uid-b');
    expect(db.messages.get('conv2'), isNotNull);
  });

  test('并发切换不会互相关闭盒子', () async {
    final db = AppDatabase.instance;
    await Future.wait(<Future<void>>[
      db.switchAccount('uid-c'),
      db.switchAccount('uid-d'),
      db.switchAccount('uid-c'),
      db.switchAccount('uid-e'),
    ]);
    // 并发里穿插写入也不应抛 HiveError。
    await db.meta.put('last', 'x');
    expect(db.accountKey, isNotEmpty);
    expect(db.meta.get('last'), 'x');
  });

  test('退出登录回到未分区盒子，且不清空原账号数据', () async {
    final db = AppDatabase.instance;
    await db.switchAccount('uid-f');
    await db.contacts.put('u1', <String, dynamic>{'name': 'a'});
    await db.detachAccount();
    expect(db.accountKey, '');
    await db.switchAccount('uid-f');
    expect(db.contacts.get('u1'), isNotNull);
  });
}
