import 'package:flutter_test/flutter_test.dart';

import 'package:aiyu/core/app_version.dart';
import 'package:aiyu/core/network/update_service.dart';
import 'package:aiyu/models/update_info.dart';

UpdateInfo _info({String name = '', int code = 0}) => UpdateInfo(
      versionName: name,
      versionCode: code,
      apkUrl: 'https://example.com/app.apk',
      forceUpdate: false,
      updateLog: const [],
    );

void main() {
  group('版本名比较', () {
    test('相同版本返回 0', () {
      expect(UpdateService.compareVersionName('1.0.0', '1.0.0'), 0);
      expect(UpdateService.compareVersionName('1.0', '1.0.0'), 0);
    });

    test('更高版本返回 1', () {
      expect(UpdateService.compareVersionName('1.0.1', '1.0.0'), 1);
      expect(UpdateService.compareVersionName('2', '1.9.9'), 1);
      expect(UpdateService.compareVersionName('1.10.0', '1.9.0'), 1);
    });

    test('更低版本返回 -1', () {
      expect(UpdateService.compareVersionName('0.9.9', '1.0.0'), -1);
      expect(UpdateService.compareVersionName('1.0.0', '1.0.1'), -1);
    });
  });

  group('是否为新版本', () {
    test('versionCode 更高才算新版本', () {
      expect(UpdateService.isNewer(_info(code: AppVersion.versionCode + 1)), true);
    });

    test('versionName 相同即使 versionCode 更大也不算新版本', () {
      expect(
        UpdateService.isNewer(
          _info(name: AppVersion.versionName, code: AppVersion.versionCode + 1),
        ),
        false,
      );
    });

    test('versionName 更低即使 versionCode 更大也不算新版本', () {
      expect(
        UpdateService.isNewer(_info(name: '0.0.1', code: 99999)),
        false,
      );
    });

    test('versionName 更高才算新版本', () {
      expect(
        UpdateService.isNewer(
          _info(name: '9.9.9', code: AppVersion.versionCode),
        ),
        true,
      );
    });

    test('versionCode 相同不算新版本', () {
      expect(UpdateService.isNewer(_info(code: AppVersion.versionCode)), false);
    });

    test('versionCode 更低不算新版本', () {
      expect(UpdateService.isNewer(_info(code: AppVersion.versionCode - 1)), false);
    });

    test('没有 versionCode 时按 versionName 判断', () {
      expect(UpdateService.isNewer(_info(name: '99.0.0')), true);
      expect(UpdateService.isNewer(_info(name: AppVersion.versionName)), false);
      expect(UpdateService.isNewer(_info(name: '0.0.1')), false);
    });

    test('版本信息完全缺失时不算新版本', () {
      expect(UpdateService.isNewer(_info()), false);
    });
  });
}
