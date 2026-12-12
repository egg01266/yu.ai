/// 远端 update.json 对应的更新信息。
class UpdateInfo {
  final String versionName;
  final int versionCode;
  final String apkUrl;
  final bool forceUpdate;
  final List<String> updateLog;

  const UpdateInfo({
    required this.versionName,
    required this.versionCode,
    required this.apkUrl,
    required this.forceUpdate,
    required this.updateLog,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    final rawLog = json['updateLog'];
    final log = rawLog is List
        ? rawLog.map((e) => e.toString()).toList()
        : const <String>[];
    return UpdateInfo(
      versionName: (json['versionName'] ?? '').toString(),
      versionCode: (json['versionCode'] as num?)?.toInt() ?? 0,
      apkUrl: (json['apkUrl'] ?? '').toString(),
      forceUpdate: (json['forceUpdate'] ?? false) as bool,
      updateLog: log,
    );
  }
}
