import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';

/// 崩溃页：界面构建出错时替换掉出错的那块，未捕获的异步异常则弹窗提示。
///
/// 「重载界面」会把整棵界面树重建一遍（数据都存在本地，不丢）；
/// 真正的进程重启需要系统配合，这里做不到。
class CrashGuard {
  CrashGuard._();

  /// 全局导航，用来在任意时刻弹出错误提示。
  static final navigatorKey = GlobalKey<NavigatorState>();

  /// 每加一次，界面根节点就整棵重建。
  static final epoch = ValueNotifier<int>(0);

  /// 最近一次错误，诊断页可以看到。
  static String? lastError;

  static bool _dialogOpen = false;

  static void install() {
    ErrorWidget.builder = (details) => CrashPage(
          title: '这个页面出了点问题',
          details: '${details.exception}\n${details.stack}',
        );
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack);
      return true;
    };
  }

  /// 上报一个错误：记下来，并在界面上提示一次（同一时间只弹一个）。
  ///
  /// 网络类异常（切后台被系统掐断 socket、切网络、服务端断开）属于正常现象，
  /// 只在日志里留痕，不弹「应用出了点问题」。
  static void report(Object error, StackTrace? stack, {String source = '应用出了点问题'}) {
    final text = _trim('$error\n${stack ?? ''}');
    lastError = text;
    debugPrint('[crash] $text');
    if (_isNetworkError(error)) return;
    if (_isStorageHiccup(error)) return;
    final nav = navigatorKey.currentState;
    if (nav == null || _dialogOpen || !nav.mounted) return;
    _dialogOpen = true;
    unawaited(showDialog<void>(
      context: nav.context,
      builder: (_) => _CrashDialog(title: source, details: text),
    ).whenComplete(() => _dialogOpen = false));
  }

  /// 连接层的错误（Socket / TLS / HTTP）不是程序 bug，用户只会在意「断线了」，
  /// 这类线索由界面上的断线横幅负责，不该打断用户。
  static bool _isNetworkError(Object error) {
    if (error is SocketException ||
        error is HandshakeException ||
        error is TlsException ||
        error is HttpException) {
      return true;
    }
    final text = error.toString();
    const marks = [
      'SocketException',
      'HandshakeException',
      'TlsException',
      'HttpException',
      'Software caused connection abort',
      'Connection reset by peer',
      'Connection closed',
      'Broken pipe',
      'Connection refused',
      'Network is unreachable',
      'OS Error',
    ];
    return marks.any(text.contains);
  }

  /// 本地库的瞬时问题（换号瞬间的旧盒子、写盘被打断）会在下一次读写自愈，
  /// 不值得打断用户；只留日志。真正的崩溃仍然走上面的弹窗。
  static bool _isStorageHiccup(Object error) {
    if (error is HiveError) return true;
    final text = error.toString();
    return text.contains('HiveError') ||
        text.contains('Box has already been closed') ||
        text.contains('Box not found');
  }

  /// 重载界面。
  static void reload() {
    final nav = navigatorKey.currentState;
    if (nav != null && nav.mounted) {
      // 先把弹出来的页面全部收掉，避免停留在出错的那个页面上。
      nav.popUntil((route) => route.isFirst);
    }
    epoch.value++;
  }

  static String _trim(String text) =>
      text.length > 4000 ? '${text.substring(0, 4000)}…' : text;
}

/// 崩溃页。不依赖应用主题，出错时主题本身可能已经建不出来。
class CrashPage extends StatelessWidget {
  const CrashPage({super.key, required this.title, required this.details});

  final String title;
  final String details;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F9),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber_rounded,
                  size: 48, color: Color(0xFFE08A00)),
              const SizedBox(height: 16),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1B1D21),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '你的聊天记录和设置都在。可以复制错误信息反馈，或者重载界面继续使用。',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: Color(0xFF6B7178),
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: _Details(details: details),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        await Clipboard.setData(
                            ClipboardData(text: 'OctChat Plus 崩溃信息\n$details'));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('错误信息已复制')),
                        );
                      },
                      child: const Text('复制错误信息'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: CrashGuard.reload,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF3390EC),
                      ),
                      child: const Text('重载界面'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CrashDialog extends StatelessWidget {
  const _CrashDialog({required this.title, required this.details});

  final String title;
  final String details;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 17)),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '刚出了一个意外错误，已记下详细信息。你可以继续使用，也可以重载界面。',
              style: TextStyle(fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 8),
            _Details(details: details, compact: true),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('继续使用'),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            CrashGuard.reload();
          },
          child: const Text('重载界面'),
        ),
      ],
    );
  }
}

/// 错误详情：默认折叠成一行，点开看全文。
class _Details extends StatefulWidget {
  const _Details({required this.details, this.compact = false});

  final String details;
  final bool compact;

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final dark = const Color(0xFF1E2228);
    final text = SingleChildScrollView(
      child: SelectableText(
        widget.details.trim(),
        style: const TextStyle(
          fontSize: 12,
          height: 1.4,
          color: Color(0xFFC9D1D9),
          fontFamily: 'monospace',
        ),
      ),
    );
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(
        maxHeight: widget.compact ? 150 : double.infinity,
      ),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: dark,
        borderRadius: BorderRadius.circular(10),
      ),
      child: GestureDetector(
        onTap: () => setState(() => _open = !_open),
        behavior: HitTestBehavior.opaque,
        child: !_open
            ? Text(
                widget.details.trim().split('\n').first,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFFC9D1D9),
                  fontFamily: 'monospace',
                ),
              )
            : text,
      ),
    );
  }
}
