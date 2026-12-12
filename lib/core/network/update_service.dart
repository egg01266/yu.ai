import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/app_version.dart';
import '../../models/update_info.dart';

/// 检查远端更新信息。
class UpdateService {
  UpdateService._();

  /// 远端 update.json 地址（GitHub Pages）。
  static const String updateJsonUrl =
      'https://egg012ks.github.io/yu.ai-update/update.json';

  /// 拉取并解析更新信息。
  ///
  /// 只有远端版本**严格高于**当前版本时才返回 [UpdateInfo]；
  /// 版本相同、更低或数据无效一律返回 `null`（视为已是最新）。
  /// 网络或解析失败会抛出异常，由调用方处理。
  static Future<UpdateInfo?> checkForUpdate() async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      responseType: ResponseType.plain,
    ));

    final resp = await dio.get<String>(updateJsonUrl);
    final raw = resp.data;
    if (raw == null || raw.trim().isEmpty) return null;

    final decoded = jsonDecode(raw);
    final map = decoded is Map
        ? decoded.cast<String, dynamic>()
        : <String, dynamic>{};
    final info = UpdateInfo.fromJson(map);

    if (isNewer(info)) return info;
    return null;
  }

  /// 判断远端版本是否比当前版本更新。
  ///
  /// 以 `versionName`（展示版本号）为准：只有严格高于当前版本才算新版本，
  /// 相同或更低都视为已是最新；`versionCode` 仅在 `versionName` 缺失或
  /// 无法解析时作为兜底。
  static bool isNewer(UpdateInfo info) {
    final remoteName = info.versionName.trim();
    if (_hasNumber(remoteName)) {
      return compareVersionName(remoteName, AppVersion.versionName) > 0;
    }
    if (info.versionCode > 0) {
      return info.versionCode > AppVersion.versionCode;
    }
    return false;
  }

  static bool _hasNumber(String raw) => RegExp(r'\d').hasMatch(raw);

  /// 逐段比较版本名，返回 1（a 更新）、0（相同）、-1（a 更旧）。
  static int compareVersionName(String a, String b) {
    final pa = _segments(a);
    final pb = _segments(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x > y ? 1 : -1;
    }
    return 0;
  }

  static List<int> _segments(String raw) {
    final parts = raw.trim().split(RegExp(r'[.+\-_ ]'));
    return parts
        .where((e) => e.isNotEmpty)
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
  }
}
