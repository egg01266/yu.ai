import 'dart:async';

import 'jsvm.dart';
import 'plugin_host.dart';

/// 一条命中的指令。
class InstructionHit {
  final InstalledPlugin plugin;
  final String pattern;
  final String handler;
  final List<String> args;

  const InstructionHit({
    required this.plugin,
    required this.pattern,
    required this.handler,
    required this.args,
  });
}

/// 一次派发的结果。
class InstructionRun {
  final InstructionHit hit;
  final String output;
  final String? error;
  /// 扩展在这一轮里挂到回复上的图片（本地绝对路径）。
  final List<String> images;

  const InstructionRun({
    required this.hit,
    this.output = '',
    this.error,
    this.images = const [],
  });
  bool get ok => error == null;
}

/// 指令路由：把用户输入里的 `<pattern:参数>` 交给对应扩展的 handler 执行。
///
/// 爱语的指令模型很朴素——正则匹配、捕获组当参数、handler 是扩展里声明的
/// 全局函数。这里只复刻这套语义，不引入新的 DSL：pattern 直接当 Dart 正则用，
/// 并且要求它必须以 `<` 开头，避免扩展用裸正则劫持正常对话。
class InstructionRouter {
  final PluginInstaller installer;
  final JsVm Function() createRuntime;

  /// 指令专用的常驻运行时。
  ///
  /// 不能每条指令都新建一个再 dispose：dispose 会去收 JS 线程，
  /// 一旦那边还有排队中的活儿就整个卡住（实测会冻住界面）。
  JsVm? _runtime;

  InstructionRouter({required this.installer, required this.createRuntime});

  JsVm _engine() => _runtime ??= createRuntime();

  /// 找出所有已启用扩展里匹配得上的指令，返回命中的第一条。
  Future<InstructionHit?> match(String text) async {
    if (text.trim().isEmpty) return null;
    final plugins = await installer.installed();
    for (final plugin in plugins) {
      if (!plugin.enabled) continue;
      if (engineFromName(plugin.engine) != PluginEngine.aiyu) continue;
      final specs = await JsVm.instructionsOf(plugin);
      for (final spec in specs) {
        final pattern = (spec['pattern'] ?? '').toString();
        final handler = (spec['handler'] ?? '').toString();
        if (pattern.isEmpty || handler.isEmpty) continue;
        if (!pattern.trimLeft().startsWith('<')) continue;
        RegExp re;
        try {
          re = RegExp(pattern);
        } catch (_) {
          continue;
        }
        final m = re.firstMatch(text);
        if (m == null) continue;
        // 爱语的约定：handler 收到的是**完整匹配文本**，参数由模块自己解析
        // （官方样例里就是这么写的：`matchedText.match(/<x:(.+)>/)`）。
        // 所以这里传 group(0)，不要自作聪明只传捕获组。
        return InstructionHit(
          plugin: plugin,
          pattern: pattern,
          handler: handler,
          args: <String>[m.group(0) ?? m.input.substring(m.start, m.end)],
        );
      }
    }
    return null;
  }

  /// 找到就执行，找不到返回 null（调用方继续走正常聊天流程）。
  Future<InstructionRun?> dispatch(String text) async {
    final hit = await match(text);
    if (hit == null) return null;
    final runtime = _engine();
    try {
      final output = await runtime.callHandler(
        hit.plugin,
        hit.handler,
        hit.args,
        keepPump: true,
      );
      return InstructionRun(
        hit: hit,
        output: output,
        images: runtime.takePendingImages(),
      );
    } catch (e) {
      return InstructionRun(
        hit: hit,
        error: e.toString(),
        images: runtime.takePendingImages(),
      );
    }
  }
}