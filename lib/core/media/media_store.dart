import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// 图片 / 视频文件类型。
enum MediaKind { image, video }

/// 选好并已复制进应用目录的一份媒体文件。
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

/// 媒体选取与本地存放。选完的文件会被复制到应用目录，
/// 避免系统清理缓存后图片失效。
class MediaStore {
  MediaStore._();

  static const _images = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif'};
  static const _videos = {
    'mp4', 'mpeg', 'mpg', 'mov', 'avi', 'flv', 'webm', 'wmv', '3gp', '3gpp',
  };

  static String extOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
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

  /// 选一个文件并复制到应用目录。
  static Future<PickedMedia?> pick(MediaKind kind) async {
    final result = await FilePicker.platform.pickFiles(
      type: kind == MediaKind.video ? FileType.video : FileType.image,
      allowMultiple: false,
      withData: false,
    );
    final src = result?.files.single.path;
    if (src == null || src.isEmpty) return null;
    final ext = extOf(src);
    final supported = kind == MediaKind.video ? _videos : _images;
    if (!supported.contains(ext)) return null;
    final mime = mimeOf(ext, kind);
    if (mime == null) return null;
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/media');
    await dir.create(recursive: true);
    final dst = '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await File(src).copy(dst);
    return PickedMedia(path: dst, kind: kind, mime: mime);
  }

  static Future<void> delete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // 文件已不在时忽略。
    }
  }
}
