import 'package:flutter/foundation.dart';

import '../state/session_controller.dart';
import '../state/settings_controller.dart';
import 'runtime/jsvm.dart';
import 'runtime/plugin_chat.dart';
import 'runtime/plugin_host.dart';
import 'runtime/plugin_prompt.dart';
import 'runtime/plugin_tools.dart';

/// 扩展（模块）系统的门面。
///
/// 运行时（[JsVm]）、安装器（[PluginInstaller]）、提示词/工具注册表都在这
/// 里实例化一次，界面只跟这个 controller 打交道：列表、开关、授权、卸载、
/// 运行、看日志。
class ExtensionController extends ChangeNotifier {
  ExtensionController({
    required this.settings,
    required this.sessions,
  }) {
    vm.chatAccess = PluginChatAccess(
      sessionIdOf: () => sessions.activeSessionId,
      loadRecent: (limit) async {
        final list = await sessions.recentMessages(limit);
        return [
          for (final m in list)
            PluginChatMessage(
              role: m.role.code,
              content: m.content,
              ts: m.timestampMs,
            )
        ];
      },
      appendMessage: (role, content) =>
          sessions.appendFromExtension(role: role, content: content),
    )..onChanged = (id) => notifyListeners();
    vm.profileKeyProvider = (providerId) async =>
        settings.profiles.keyOf(providerId);
    vm.currentModelName = () => settings.activeProfile.model;
    vm.runtimePrompts = runtimePrompts;
    vm.onToast = (message) => toast?.call(message);
  }

  final SettingsController settings;
  final SessionController sessions;

  final PluginRepositoryClient _repo = PluginRepositoryClient();
  late final PluginInstaller installer = PluginInstaller(_repo);
  final JsVm vm = JsVm();

  /// 插件运行期注入的系统提示词（与 plugin.json 里静态声明的并存）。
  final RuntimePromptStore runtimePrompts = RuntimePromptStore();

  /// 插件声明的工具，交给模型调用。
  final PluginToolRegistry tools = PluginToolRegistry();

  /// 插件声明的角色变体。
  final PluginPromptRegistry prompts = PluginPromptRegistry();

  List<InstalledPlugin> _plugins = [];
  List<InstalledPlugin> get plugins => List.unmodifiable(_plugins);

  bool _loading = true;
  bool get loading => _loading;

  /// 界面层的轻提示（比如插件调 toast）。
  void Function(String message)? toast;

  Stream<JsLog> get logs => vm.logs;

  Future<void> load() async {
    _loading = true;
    notifyListeners();
    try {
      _plugins = await installer.installed();
      await _refreshInjection();
    } catch (e) {
      debugPrint('[extensions] 载入失败：$e');
    }
    _loading = false;
    notifyListeners();
  }

  Future<void> _refreshInjection() async {
    try {
      await prompts.refresh(_plugins);
      await tools.refresh(_plugins);
    } catch (e) {
      debugPrint('[extensions] 提示词/工具刷新失败：$e');
    }
  }

  /// 从任意路径的包文件安装。当前只支持本地包，信任提示由界面负责。
  Future<InstalledPlugin> installFile(String path) async {
    final plugin = await installer.installLocal(path, trustUnverified: true);
    await load();
    return plugin;
  }

  Future<void> uninstall(String id) async {
    await installer.uninstall(id);
    await load();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await installer.setEnabled(id, enabled);
    await load();
  }

  Future<void> grant(String id, String permission, bool granted) async {
    await installer.grant(id, permission, granted);
    await load();
  }

  Future<List<String>> declaredPermissions(InstalledPlugin plugin) =>
      installer.declaredPermissions(plugin);

  Future<bool> hasHtmlEntry(InstalledPlugin plugin) async {
    final entry = await PluginInstaller.aiyuHtmlEntry(plugin);
    return entry != null;
  }

  /// 运行插件的某个入口/动作。action 为空表示跑主入口。
  Future<void> run(InstalledPlugin plugin, {String? action}) =>
      vm.runPlugin(plugin, action: action);

}
