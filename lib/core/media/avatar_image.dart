import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 把用户选的图压成 128×128 的正方形 PNG，中心裁切。
///
/// 头像要存服务端（base64），不压的话一张手机原图就是好几 MB，
/// 服务端限制 400KB，客户端先在本地把尺寸和体积降下来。
Future<Uint8List> squareAvatarPng(Uint8List raw, {int size = 128}) async {
  final codec = await ui.instantiateImageCodec(raw);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final side = image.width < image.height ? image.width : image.height;
    final left = ((image.width - side) / 2).roundToDouble();
    final top = ((image.height - side) / 2).roundToDouble();
    final src = Rect.fromLTWH(left, top, side.toDouble(), side.toDouble());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final dst = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final scaled = await picture.toImage(size, size);
    try {
      final data = await scaled.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('头像编码失败');
      return data.buffer.asUint8List();
    } finally {
      scaled.dispose();
      picture.dispose();
    }
  } finally {
    image.dispose();
    codec.dispose();
  }
}
