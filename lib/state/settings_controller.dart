import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用级设置：主题模式、本机昵称。持久化到 SharedPreferences。
class SettingsController extends ChangeNotifier {
  static const String _kThemeMode = 'theme_mode';
  static const String _kNickname = 'nickname';
  static const String _kAvatarSeed = 'avatar_seed';

  ThemeMode _themeMode = ThemeMode.system;
  String _nickname = '我';
  int _avatarSeed = 0;

  late SharedPreferences _prefs;

  ThemeMode get themeMode => _themeMode;
  String get nickname => _nickname;
  int get avatarSeed => _avatarSeed;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();

    final modeIndex = _prefs.getInt(_kThemeMode) ?? ThemeMode.system.index;
    _themeMode = ThemeMode.values[
        modeIndex >= 0 && modeIndex < ThemeMode.values.length
            ? modeIndex
            : ThemeMode.system.index];
    _nickname = _prefs.getString(_kNickname) ?? '我';
    _avatarSeed = _prefs.getInt(_kAvatarSeed) ?? 0;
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
}
