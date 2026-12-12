import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 用量统计（F-017 的落地版）。
///
/// 不依赖服务端返回的 usage 字段——很多兼容网关不给——所以按收发字符数粗估
/// token，再乘单价算一个「参考费用」。数字只用来提醒别把额度烧穿，不做账。
class UsageStore extends ChangeNotifier {
  static const _kDay = 'usage_day';
  static const _kTodayReq = 'usage_today_requests';
  static const _kTodayIn = 'usage_today_in';
  static const _kTodayOut = 'usage_today_out';
  static const _kTotalReq = 'usage_total_requests';
  static const _kTotalIn = 'usage_total_in';
  static const _kTotalOut = 'usage_total_out';
  static const _kPrice = 'usage_price_per_million';
  static const _kAlert = 'usage_alert_yuan';

  int todayRequests = 0;
  int todayInChars = 0;
  int todayOutChars = 0;
  int totalRequests = 0;
  int totalInChars = 0;
  int totalOutChars = 0;

  /// 参考单价，元 / 百万 token，用户可改。
  double pricePerMillion = 2.0;

  /// 当日费用超过这个数就提醒一次。
  double alertYuan = 10.0;

  bool _alertedToday = false;

  /// 粗估：中文 1 字≈1 token，英文 4 字符≈1 token，取折中 2 字符 1 token。
  static int tokensOf(int chars) => (chars / 2).round();

  int get todayTokens => tokensOf(todayInChars + todayOutChars);
  int get totalTokens => tokensOf(totalInChars + totalOutChars);
  double get todayCost => todayTokens / 1000000 * pricePerMillion;
  double get totalCost => totalTokens / 1000000 * pricePerMillion;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final today = _todayKey();
    if (p.getString(_kDay) != today) {
      await p.setString(_kDay, today);
      await p.setInt(_kTodayReq, 0);
      await p.setInt(_kTodayIn, 0);
      await p.setInt(_kTodayOut, 0);
    }
    todayRequests = p.getInt(_kTodayReq) ?? 0;
    todayInChars = p.getInt(_kTodayIn) ?? 0;
    todayOutChars = p.getInt(_kTodayOut) ?? 0;
    totalRequests = p.getInt(_kTotalReq) ?? 0;
    totalInChars = p.getInt(_kTotalIn) ?? 0;
    totalOutChars = p.getInt(_kTotalOut) ?? 0;
    pricePerMillion = p.getDouble(_kPrice) ?? 2.0;
    alertYuan = p.getDouble(_kAlert) ?? 10.0;
    notifyListeners();
  }

  /// 记一次请求。返回 true 表示「刚好越过当日告警线」，调用方弹一次提示即可。
  Future<bool> record({required int inChars, required int outChars}) async {
    final p = await SharedPreferences.getInstance();
    final today = _todayKey();
    if (p.getString(_kDay) != today) {
      await p.setString(_kDay, today);
      todayRequests = 0;
      todayInChars = 0;
      todayOutChars = 0;
      _alertedToday = false;
    }
    todayRequests += 1;
    todayInChars += inChars;
    todayOutChars += outChars;
    totalRequests += 1;
    totalInChars += inChars;
    totalOutChars += outChars;

    await p.setInt(_kTodayReq, todayRequests);
    await p.setInt(_kTodayIn, todayInChars);
    await p.setInt(_kTodayOut, todayOutChars);
    await p.setInt(_kTotalReq, totalRequests);
    await p.setInt(_kTotalIn, totalInChars);
    await p.setInt(_kTotalOut, totalOutChars);
    notifyListeners();

    if (!_alertedToday && alertYuan > 0 && todayCost >= alertYuan) {
      _alertedToday = true;
      return true;
    }
    return false;
  }

  Future<void> setPrice(double value) async {
    pricePerMillion = value < 0 ? 0 : value;
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_kPrice, pricePerMillion);
    notifyListeners();
  }

  Future<void> setAlert(double value) async {
    alertYuan = value < 0 ? 0 : value;
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_kAlert, alertYuan);
    notifyListeners();
  }

  Future<void> resetToday() async {
    todayRequests = 0;
    todayInChars = 0;
    todayOutChars = 0;
    _alertedToday = false;
    final p = await SharedPreferences.getInstance();
    await p.setInt(_kTodayReq, 0);
    await p.setInt(_kTodayIn, 0);
    await p.setInt(_kTodayOut, 0);
    notifyListeners();
  }

  static String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }
}
