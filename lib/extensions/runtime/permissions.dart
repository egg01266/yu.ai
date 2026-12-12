/// 扩展权限目录与判定规则。
///
/// 早期只有 `net:http` / `tool:invoke` 两档，粒度粗到没法表达
/// 「这个插件只能读自己的数据目录」「只能访问 api.example.com」。
/// 现在统一成能力串：`<域>:<动作>`，网络再加一层主机名。
///
/// 兼容规则（老插件包不用改）：
/// - `net:http` 仍然放行任意主机；
/// - `file:read` / `file:write` 仍指「用户选的文件」，与沙箱目录的
///   `fs:read` / `fs:write` 分开；
/// - 未在目录里登记的权限名一律按「自定义权限」处理，照常逐项授权，
///   只是没有中文说明——这样插件先于内核升级也不会被卡死。
library;

enum PermissionRisk { low, medium, high }

class PluginPermission {
  /// 权限 id，也是写进插件记录 `granted[]` 的字符串。
  final String id;
  final String label;
  final String detail;
  final PermissionRisk risk;

  const PluginPermission(this.id, this.label, this.detail, this.risk);

  bool get isHostScoped => id.startsWith(hostPrefix);
}

/// 网络主机权限的前缀：`net:host:api.example.com`。
const hostPrefix = 'net:host:';

/// 通配式网络权限：授予后不再逐主机检查。
const netAnyPermission = 'net:http';

const PermissionCatalog = <PluginPermission>[
  PluginPermission(
    'tool:invoke',
    '被模型调用工具',
    '插件在 plugin.json 里声明的工具会出现在模型的工具列表里，由模型主动调用。',
    PermissionRisk.medium,
  ),
  PluginPermission(
    netAnyPermission,
    '访问任意网络地址',
    '允许向任意主机发起 http/https 请求。想收紧就关掉它，改授权具体的域名。',
    PermissionRisk.high,
  ),
  PluginPermission(
    'fs:read',
    '读扩展数据目录',
    '只读插件自己的私有目录（<插件>/data），碰不到用户文件和其他插件的数据。',
    PermissionRisk.low,
  ),
  PluginPermission(
    'fs:write',
    '写扩展数据目录',
    '在插件私有目录里创建、覆盖、删除文件，同样出不了这个目录。',
    PermissionRisk.medium,
  ),
  PluginPermission(
    'file:read',
    '读取用户选择的文件',
    '弹出系统文件选择器，用户选中哪个才读哪个，插件拿不到路径之外的东西。',
    PermissionRisk.medium,
  ),
  PluginPermission(
    'file:write',
    '保存文件到用户选择的位置',
    '弹出系统保存对话框，由用户决定文件落在哪里。',
    PermissionRisk.medium,
  ),
  PluginPermission(
    'storage',
    '读写扩展设置',
    '保存 API 地址、开关这类非敏感配置，与设置页共用同一份存储。',
    PermissionRisk.low,
  ),
  PluginPermission(
    'secret:read',
    '读取扩展保存的密钥',
    '只能读回插件自己写进去的密钥，读不到别的插件或主应用的凭证。',
    PermissionRisk.high,
  ),
  PluginPermission(
    'secret:write',
    '保存密钥',
    '把密钥写进系统加密存储（EncryptedSharedPreferences）。',
    PermissionRisk.high,
  ),
  PluginPermission(
    'llm:key',
    '使用聊天里配置的模型 Key',
    '复用用户在设置里填好的服务商 Key，免去重复填写。只返回 Key 本身，不暴露地址与模型名。',
    PermissionRisk.high,
  ),
  PluginPermission(
    'chat:read',
    '读取当前会话',
    '读取当前打开会话的最近若干条消息（含用户输入），用于做上下文相关的功能。',
    PermissionRisk.high,
  ),
  PluginPermission(
    'chat:write',
    '向会话写入消息',
    '以助手身份往当前会话追加一条消息，会出现在聊天记录里。',
    PermissionRisk.high,
  ),
  PluginPermission(
    'prompt:inject',
    '注入系统提示词',
    '插件可以影响模型的角色设定与行为规则，属于强能力。',
    PermissionRisk.high,
  ),
];

/// 给 UI 用的说明文本；目录里没有的权限按自定义处理。
PluginPermission describePermission(String id) {
  for (final p in PermissionCatalog) {
    if (p.id == id) return p;
  }
  if (id.startsWith(hostPrefix)) {
    final host = id.substring(hostPrefix.length);
    return PluginPermission(
      id,
      '访问 $host',
      '只允许向 $host 发起请求，其他主机仍会被拒绝。',
      PermissionRisk.medium,
    );
  }
  if (id.startsWith('net:')) {
    return PluginPermission(id, id, '插件自定义的网络权限。', PermissionRisk.medium);
  }
  return PluginPermission(id, id, '插件自定义权限。', PermissionRisk.medium);
}

/// 判断一组已授权的能力串能否满足 [required]。
///
/// 只做「包含即放行」，不做层级推导：`fs:write` 不会自动等于 `fs:read`，
/// 需要读的插件就该把两条都声明出来——授权页上用户看到什么就是什么。
bool permissionAllows(Iterable<String> granted, String required) {
  for (final g in granted) {
    if (g == required) return true;
    // 通配网络权限覆盖任意具体主机。
    if (required.startsWith(hostPrefix) && g == netAnyPermission) return true;
  }
  return false;
}

/// 从已授权列表里挑出可以访问的主机名（含通配时的 `*`）。
List<String> grantedHosts(Iterable<String> granted) {
  final out = <String>[];
  for (final g in granted) {
    if (g == netAnyPermission) {
      out.add('*');
    } else if (g.startsWith(hostPrefix)) {
      final host = g.substring(hostPrefix.length).trim().toLowerCase();
      if (host.isNotEmpty) out.add(host);
    }
  }
  return out;
}

/// 按声明顺序去重，保证权限页每次打开的顺序稳定。
List<String> normalizePermissions(Iterable<String> ids) {
  final seen = <String>{};
  final out = <String>[];
  for (final raw in ids) {
    final id = raw.trim();
    if (id.isEmpty || !seen.add(id)) continue;
    out.add(id);
  }
  return out;
}