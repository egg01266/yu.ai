import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'oct_client.dart';

/// 一次上传完成后的结果。
class UploadedFile {
  final String fileId;
  final String sha256;
  final int size;

  const UploadedFile({
    required this.fileId,
    required this.sha256,
    required this.size,
  });
}

/// `file.*` 文件缓存通道：分块上传、分块下载、校验与签收。
class FileTransfer {
  final OctClient client;

  FileTransfer(this.client);

  // ---------------------------------------------------------------- 上传

  /// 上传一个文件并等 `file.commit` 通过。
  ///
  /// [targetUid] 与 [groupId] 二选一；私聊非图片附件要求双方为好友（服务端强校验）。
  Future<UploadedFile> upload({
    required File file,
    required String fileName,
    required String mime,
    String? targetUid,
    String? groupId,
    bool encrypted = false,
    int durationMs = 0,
    void Function(int sent, int total)? onProgress,
  }) async {
    final length = await file.length();
    if (length <= 0 || length > OctLimits.maxFileBytes) {
      throw OctProtocolException('文件大小不合法，上限 64 MB');
    }
    final sha = await _sha256OfFile(file);
    final fileId = OctFrames.newFileId();

    final ready = await client.request({
      't': 'file.request',
      'file_id': fileId,
      'to': targetUid,
      'group': groupId,
      'file_size': length,
      'plain_size': length,
      'sha256': sha,
      'mime': mime,
      'file_name': fileName,
      'chunk': OctLimits.chunkBytes,
      'enc': encrypted,
      if (durationMs > 0) 'duration_ms': durationMs,
    });

    var offset = (ready['offset'] as num?)?.toInt() ?? 0;

    final raf = await file.open();
    try {
      final buffer = Uint8List(OctLimits.chunkBytes);
      while (offset < length) {
        await raf.setPosition(offset);
        final read = await raf.readInto(buffer);
        if (read <= 0) break;
        final chunk = buffer.sublist(0, read);
        client.send({
          't': 'file.chunk',
          'file_id': fileId,
          'offset': offset,
          'bin': base64Of(chunk),
        });
        offset += read;
        onProgress?.call(offset, length);
        // 服务端不回 file.chunk，靠写入队列排队；每块让出一拍避免把连接塞满。
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      await raf.close();
    }

    await client.request({
      't': 'file.commit',
      'file_id': fileId,
      'sha256': sha,
    });

    return UploadedFile(fileId: fileId, sha256: sha, size: length);
  }

  // ---------------------------------------------------------------- 下载

  /// 按 `offset/length` 循环拉取，落到 [savePath]，校验 SHA-256 后 `file.ack`。
  Future<String> download({
    required String fileId,
    required int size,
    required String expectedSha256,
    required String savePath,
    void Function(int received, int total)? onProgress,
  }) async {
    final file = File(savePath);
    await file.parent.create(recursive: true);
    final sink = file.openWrite();

    var offset = 0;
    try {
      while (offset < size) {
        final part = await client.request({
          't': 'file.fetch',
          'file_id': fileId,
          'offset': offset,
          'length': min(OctLimits.chunkBytes, size - offset),
        });
        final bin = part['bin'] as String? ?? '';
        final bytes = base64Decode(bin);
        sink.add(bytes);
        offset += bytes.length;
        onProgress?.call(offset, size);
        if (part['eof'] == true && bytes.isEmpty) break;
      }
    } finally {
      await sink.flush();
      await sink.close();
    }

    final actual = await _sha256OfFile(file);
    if (expectedSha256.isNotEmpty && actual != expectedSha256.toLowerCase()) {
      await file.delete();
      throw OctProtocolException('文件 SHA-256 校验失败');
    }

    await client.request({
      't': 'file.ack',
      'file_id': fileId,
      'sha256': actual,
    });
    return savePath;
  }

  // ---------------------------------------------------------------- 工具

  static String base64Of(List<int> bytes) => base64Encode(bytes);

  static Future<String> _sha256OfFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
