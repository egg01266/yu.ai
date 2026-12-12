import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

/// 一次正在跑的回复。
///
/// 它不属于聊天页，而是挂在 [ReplyHub] 上：用户中途退出聊天框、或者把整个
/// 应用切到后台，请求都继续跑，直到拿到完整回复再落库。
/// 重新回到这个会话时，聊天页会重新挂上来，把已经收到的字接着显示。
class ReplyTask extends ChangeNotifier {
  ReplyTask(this.sessionId);

  final String sessionId;

  /// 想主动停止时才取消；离开页面不碰它。
  final CancelToken token = CancelToken();

  final StringBuffer text = StringBuffer();
  final StringBuffer reasoning = StringBuffer();
  final List<Map<String, dynamic>> tools = [];

  /// 当前正在做什么（联网搜索 / 调用某个工具），给气泡上的提示用。
  String toolStatus = '';

  /// 已经连上服务、收到过第一个字。
  bool received = false;

  bool _running = true;
  bool get running => _running;

  bool get cancelled => token.isCancelled;

  String get textValue => text.toString();
  String get reasoningValue => reasoning.toString();

  void writeText(String chunk) {
    text.write(chunk);
    received = true;
    notifyListeners();
  }

  void writeReasoning(String chunk) {
    reasoning.write(chunk);
    received = true;
    notifyListeners();
  }

  void setToolStatus(String value) {
    if (toolStatus == value) return;
    toolStatus = value;
    notifyListeners();
  }

  void addTool(Map<String, dynamic> log) {
    tools.add(log);
    notifyListeners();
  }

  /// 收尾：标记为已结束，通知还挂着的界面。
  void close() {
    if (!_running) return;
    _running = false;
    toolStatus = '';
    notifyListeners();
  }

  /// 用户主动点了「停止」。
  void stop() {
    if (token.isCancelled) return;
    token.cancel();
  }
}

/// 全局的「还在跑的回复」登记处。
///
/// 聊天页只是它的一个观察者，页面销毁不会影响 [ReplyTask] 本身，
/// 所以退出聊天框、退出应用之后回复还能继续写完并保存。
class ReplyHub {
  ReplyHub._();

  static final ReplyHub instance = ReplyHub._();

  final Map<String, ReplyTask> _tasks = {};

  ReplyTask? of(String sessionId) => _tasks[sessionId];

  bool isRunning(String sessionId) => _tasks[sessionId]?.running ?? false;

  /// 还有没有没跑完的回复（退出应用时要看这个）。
  bool get hasActive => _tasks.values.any((t) => t.running);

  /// 开一次新回复；同一会话如果还有没跑完的，先把它停掉。
  ReplyTask begin(String sessionId) {
    final old = _tasks[sessionId];
    if (old != null && old.running) {
      old.stop();
      old.close();
    }
    final task = ReplyTask(sessionId);
    _tasks[sessionId] = task;
    return task;
  }

  /// 回复结束后从登记处摘掉。
  void end(ReplyTask task) {
    task.close();
    if (identical(_tasks[task.sessionId], task)) {
      _tasks.remove(task.sessionId);
    }
  }

  /// 用户主动停止。
  void stop(String sessionId) => _tasks[sessionId]?.stop();
}