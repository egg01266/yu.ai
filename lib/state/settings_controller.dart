import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用级设置：主题模式、本机昵称、聊天背景图。持久化到 SharedPreferences。
class SettingsController extends ChangeNotifier {
  static const String _kThemeMode = 'theme_mode';
  static const String _kNickname = 'nickname';
  static const String _kAvatarSeed = 'avatar_seed';
  static const String _kChatWallpaper = 'chat_wallpaper';
  static const String _kConvWallpaper = 'chat_wallpaper.conv.';

  ThemeMode _themeMode = ThemeMode.system;
  String _nickname = '我';
  int _avatarSeed = 0;
  String _chatWallpaper = '';

  late SharedPreferences _prefs;

  ThemeMode get themeMode => _themeMode;
  String get nickname => _nickname;
  int get avatarSeed => _avatarSeed;

  /// 聊天背景图路径；空串表示用默认底色。
  String get chatWallpaper => _chatWallpaper;

  bool get hasChatWallpaper =>
      _chatWallpaper.isNotEmpty && File(_chatWallpaper).existsSync();

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();

    final modeIndex = _prefs.getInt(_kThemeMode) ?? ThemeMode.system.index;
    _themeMode = ThemeMode.values[
        modeIndex >= 0 && modeIndex < ThemeMode.values.length
            ? modeIndex
            : ThemeMode.system.index];
    _nickname = _prefs.getString(_kNickname) ?? '我';
    _avatarSeed = _prefs.getInt(_kAvatarSeed) ?? 0;
    _chatWallpaper = _prefs.getString(_kChatWallpaper) ?? '';
    if (_chatWallpaper.isNotEmpty && !File(_chatWallpaper).existsSync()) {
      // 图被系统清掉了就静默回落默认。
      _chatWallpaper = '';
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) return;
    _themeMode = mode;
    await _prefs.setInt(_kThemeMode, mode.index);
    notifyListeners();
  }

  Future<void> setNickname(String name) async {
    final next = name.trim();
    if (next.isEmpty || next == _nickname) return;
    _nickname = next;
    await _prefs.setString(_kNickname, next);
    notifyListeners();
  }

  Future<void> cycleAvatar() async {
    _avatarSeed = (_avatarSeed + 1) % 997;
    await _prefs.setInt(_kAvatarSeed, _avatarSeed);
    notifyListeners();
  }

  /// 选一张图当聊天背景；复制进应用目录，原图删了也不影响。
  Future<void> setChatWallpaper(String sourcePath) async {
    final src = File(sourcePath);
    if (!await src.exists()) return;
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/wallpaper');
    await dir.create(recursive: true);
    final name = sourcePath.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? 'jpg' : name.substring(dot + 1).toLowerCase();

    // 先清掉旧背景，避免越攒越多。
    for (final entity in dir.listSync()) {
      if (entity is File) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }

    final dst = '${dir.path}/chat_background.$ext';
    await src.copy(dst);
    _chatWallpaper = dst;
    await _prefs.setString(_kChatWallpaper, dst);
    notifyListeners();
  }

  /// 单个会话的专属背景；空串表示跟随全局。
  String convWallpaper(String conversationId) {
    if (conversationId.trim().isEmpty) return '';
    final path = _prefs.getString('$_kConvWallpaper${conversationId.trim()}') ?? '';
    if (path.isEmpty) return '';
    if (!File(path).existsSync()) return '';
    return path;
  }

  bool hasConvWallpaper(String conversationId) =>
      convWallpaper(conversationId).isNotEmpty;

  /// 给单个会话设背景：复制进应用目录，名字带会话 id，互不覆盖。
  Future<void> setConvWallpaper(String conversationId, String sourcePath) async {
    final id = conversationId.trim();
    if (id.isEmpty) return;
    final src = File(sourcePath);
    if (!await src.exists()) return;
    final dir = Directory(
        '${(await getApplicationSupportDirectory()).path}/wallpaper');
    await dir.create(recursive: true);
    final name = sourcePath.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? 'jpg' : name.substring(dot + 1).toLowerCase();
    final stamp = id.hashCode.toRadixString(16);
    final dst = '${dir.path}/conv_$stamp.$ext';
    final old = convWallpaper(id);
    await src.copy(dst);
    await _prefs.setString('$_kConvWallpaper$id', dst);
    if (old.isNotEmpty && old != dst) {
      try {
        final file = File(old);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> clearConvWallpaper(String conversationId) async {
    final id = conversationId.trim();
    if (id.isEmpty) return;
    final old = convWallpaper(id);
    await _prefs.remove('$_kConvWallpaper$id');
    if (old.isNotEmpty) {
      try {
        final file = File(old);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> clearChatWallpaper() async {
    final current = _chatWallpaper;
    _chatWallpaper = '';
    await _prefs.remove(_kChatWallpaper);
    if (current.isNotEmpty) {
      try {
        final file = File(current);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    notifyListeners();
  }
}
