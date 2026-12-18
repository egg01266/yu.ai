import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

/// 附件类型：图片 / 视频 / 普通文件。
enum MediaKind { image, video, file }

/// 选好并已复制进应用目录的一份附件。
class PickedMedia {
  final String path;
  final MediaKind kind;
  final String mime;
  final String name;
  final int size;

  const PickedMedia({
    required this.path,
    required this.kind,
    required this.mime,
    required this.name,
    required this.size,
  });

  bool get isVideo => kind == MediaKind.video;
  bool get isImage => kind == MediaKind.image;
}

/// 媒体选取与本地存放。选完的文件会被复制到应用目录，
/// 避免系统清理缓存后图片失效。
class MediaStore {
  MediaStore._();


  static String extOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  static String nameOf(String path) => path.split(RegExp(r'[\\/]')).last;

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
    if (kind == MediaKind.image) {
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
    // 普通文件：能认出类型就带上，认不出当二进制，靠系统应用兜底。
    return switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'mp4' => 'video/mp4',
      'mov' => 'video/quicktime',
      'pdf' => 'application/pdf',
      'txt' => 'text/plain',
      'md' => 'text/markdown',
      'json' => 'application/json',
      'zip' => 'application/zip',
      'rar' => 'application/vnd.rar',
      '7z' => 'application/x-7z-compressed',
      'doc' => 'application/msword',
      'docx' =>
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' =>
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'ppt' => 'application/vnd.ms-powerpoint',
      'pptx' =>
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'm4a' => 'audio/mp4',
      'apk' => 'application/vnd.android.package-archive',
      _ => 'application/octet-stream',
    };
  }

  /// 选一个图片 / 视频 / 文件并复制到应用目录。
  static Future<PickedMedia?> pick(MediaKind kind) async {
    final type = switch (kind) {
      MediaKind.image => FileType.image,
      MediaKind.video => FileType.video,
      MediaKind.file => FileType.any,
    };
    final result = await FilePicker.platform.pickFiles(
      type: type,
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
    final dst = '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await File(src).copy(dst);
    final copy = File(dst);
    return PickedMedia(
      path: dst,
      kind: kind,
      mime: mime,
      name: nameOf(src),
      size: await copy.length(),
    );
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
