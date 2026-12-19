
import 'package:flutter_test/flutter_test.dart';
import 'package:aiyu/models/message.dart';

void main() {
  test('收端把 ogg 附件还原成语音气泡', () {
    final voice = Message.fromMap(<String, dynamic>{
      'id': 'f1',
      'kind': 'file',
      'fileName': '语音 3秒.ogg',
      'mime': 'audio/ogg',
    });
    expect(voice.kind, MessageKind.audio);

    final doc = Message.fromMap(<String, dynamic>{
      'id': 'f2',
      'kind': 'file',
      'fileName': '方案.pdf',
      'mime': 'application/pdf',
    });
    expect(doc.kind, MessageKind.file);
  });
}
