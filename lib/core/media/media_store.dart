import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../llm/api_profile.dart';

enum MediaKind { image, video }

/// 选好并已存进应用目录的一份图片 / 视频。
class PickedMedia {
  final String path;
  final MediaKind kind;
  final String mime;

  const PickedMedia({
    required this.path,
    required this.kind,
    required this.mime,
  });

  bool get isVideo => kind == MediaKind.video;
}

/// 当前接入点是否支持发图片 / 视频。
///
/// 按官方文档：Kimi 的视觉模型支持图片与视频；DeepSeek 目前只有
/// `deepseek-flash` 支持图片，接口不收视频；其它接入点不开放。
enum MediaProvider { none, kimi, deepseek }

/// 图片 / 视频的选取、存放与请求格式。
class MediaStore {
  MediaStore._();

  static const _kimiImages = {
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif',
  };
  static const _deepseekImages = {'jpg', 'jpeg', 'png', 'gif', 'webp'};
  static const _videos = {
    'mp4', 'mpeg', 'mpg', 'mov', 'avi', 'flv', 'webm', 'wmv', '3gp', '3gpp',
  };

  /// Kimi 单个上传文件上限 100 MiB。
  static const kimiMaxVideoBytes = 100 * 1024 * 1024;

  static MediaProvider providerOf(ApiProfile profile) {
    final host = Uri.tryParse(profile.baseUrl)?.host.toLowerCase() ?? '';
    final id = profile.id.toLowerCase();
    if (host.contains('moonshot') || host.contains('kimi') || id == 'kimi') {
      return MediaProvider.kimi;
    }
    if (host.contains('deepseek') || id == 'deepseek') {
      return MediaProvider.deepseek;
    }
    return MediaProvider.none;
  }

  static String extOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  /// 这家接入点收不收这种文件；不收时返回给用户看的原因。
  static String? rejectReason({
    required MediaProvider provider,
    required MediaKind kind,
    required String ext,
    required int bytes,
  }) {
    if (provider == MediaProvider.none) {
      return '发图片 / 视频目前只支持 Kimi 和 DeepSeek';
    }
    if (kind == MediaKind.video) {
      if (provider != MediaProvider.kimi) return 'DeepSeek 官方接口不支持视频，视频只能发给 Kimi';
      if (!_videos.contains(ext)) return '不支持这个视频格式（支持 mp4 / mov / avi / webm 等）';
      if (bytes > kimiMaxVideoBytes) return '视频超过 100 MB，Kimi 无法接收';
      return null;
    }
    final ok = provider == MediaProvider.kimi
        ? _kimiImages.contains(ext)
        : _deepseekImages.contains(ext);
    if (!ok) {
      return provider == MediaProvider.kimi
          ? '不支持这个图片格式（支持 jpg / png / gif / webp 等）'
          : 'DeepSeek 只支持 jpg / png / gif / webp 图片';
    }
    return null;
  }

  static String? mimeOf(String ext, MediaKind kind) {
    if (kind == MediaKind.video) {
      return switch (ext) {
        'mp4' => 'video/mp4',
        'mpeg' || 'mpg' => 'video/mpeg',
        'mov' => 'video/mov',
        'avi' => 'video/avi',
        'flv' => 'video/x-flv',
        'webm' => 'video/webm',
        'wmv' => 'video/wmv',
        '3gp' || '3gpp' => 'video/3gpp',
        _ => null,
      };
    }
    return switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'bmp' => 'image/bmp',
      'heic' => 'image/heic',
      'heif' => 'image/heif',
      _ => null,
    };
  }

  /// 选一个文件并复制到应用目录（选择器给的缓存路径可能被系统清掉）。
  static Future<PickedMedia?> pick(MediaKind kind) async {
    final result = await FilePicker.platform.pickFiles(
      type: kind == MediaKind.video ? FileType.video : FileType.image,
      allowMultiple: false,
      withData: false,
    );
    final src = result?.files.single.path;
    if (src == null || src.isEmpty) return null;
    final ext = extOf(src);
    final mime = mimeOf(ext, kind);
    if (mime == null) return null;
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/media');
    await dir.create(recursive: true);
    final dst =
        '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await File(src).copy(dst);
    return PickedMedia(path: dst, kind: kind, mime: mime);
  }

  static Future<void> delete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 图片按官方文档转成 base64 的 `image_url` 分段
  /// （`data:<mime>;base64,...`，Kimi 与 DeepSeek 写法一致）。
  static Future<Map<String, dynamic>> imagePart(PickedMedia media) async {
    final bytes = await File(media.path).readAsBytes();
    return {
      'type': 'image_url',
      'image_url': {'url': 'data:${media.mime};base64,${base64Encode(bytes)}'},
    };
  }

  /// 视频分段。Kimi 官方做法：先 `POST /v1/files`（purpose=video）上传，
  /// 再用 `video_url: ms://<file_id>` 引用。
  ///
  /// 返回分段与上传得到的文件 id；文件 id 用完要删，否则占服务端配额。
  static Future<({Map<String, dynamic> part, String fileId})> videoPart({
    required PickedMedia media,
    required ApiProfile profile,
    required String apiKey,
  }) async {
    final fileId = await KimiFiles.upload(
      path: media.path,
      purpose: 'video',
      baseUrl: profile.baseUrl,
      apiKey: apiKey,
    );
    return (
      part: {
        'type': 'video_url',
        'video_url': {'url': 'ms://$fileId'},
      },
      fileId: fileId,
    );
  }
}

/// Kimi 文件上传（官方 Files API）。
class KimiFiles {
  KimiFiles._();

  static String _filesUrl(String baseUrl) {
    var u = baseUrl.trim();
    if (u.endsWith('/')) u = u.substring(0, u.length - 1);
    if (u.endsWith('/files')) return u;
    if (u.endsWith('/v1')) return '$u/files';
    return '$u/v1/files';
  }

  static Future<String> upload({
    required String path,
    required String purpose,
    required String baseUrl,
    required String apiKey,
  }) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 5),
      sendTimeout: const Duration(minutes: 5),
    ));
    final name = path.split(RegExp(r'[\\/]')).last;
    try {
      final resp = await dio.post<Map<String, dynamic>>(
        _filesUrl(baseUrl),
        options: Options(headers: {'Authorization': 'Bearer $apiKey'}),
        data: FormData.fromMap({
          'purpose': purpose,
          'file': await MultipartFile.fromFileSync(
            path,
            filename: name,
          ),
        }),
      );
      final id = (resp.data?['id'] ?? '').toString();
      if (id.isEmpty) throw Exception('Kimi 没有返回文件 ID');
      return id;
    } on DioException catch (e) {
      final msg = _messageOf(e.response?.data);
      final code = e.response?.statusCode ?? 0;
      if (code == 401) throw Exception('Kimi API Key 无效，无法上传视频');
      throw Exception('视频上传失败（${code > 0 ? 'HTTP $code' : '网络错误'}）$msg');
    }
  }

  static Future<void> delete({
    required String fileId,
    required String baseUrl,
    required String apiKey,
  }) async {
    try {
      await Dio().delete(
        '${_filesUrl(baseUrl)}/$fileId',
        options: Options(headers: {'Authorization': 'Bearer $apiKey'}),
      );
    } catch (_) {
      // 删不掉只占配额，不影响这次对话。
    }
  }

  static String _messageOf(dynamic data) {
    if (data is Map) {
      final err = data['error'];
      if (err is Map && err['message'] is String) return '：${err['message']}';
    }
    return '';
  }
}
