/// 应用配置：对话、上下文、网络、隐私、外观。
///
/// 接入信息（地址 / 模型 / 协议 / Key）由 `ProfileStore` 的档案管理，
/// 这里只放与档案无关的全局开关。
class AppConfig {
  /// 思考程度：auto / low / medium / high
  String thinkingLevel;

  /// 是否展示思考过程（reasoning_content / thinking_delta）
  bool showReasoning;

  /// 兼容模式：把除首条外的 system 降级成 user
  bool compatibilityMode;

  /// 是否连顶部 system（人设）一起转换
  bool convertTopSystem;

  /// 停用 3 分钟请求超时
  bool disableTimeout;

  /// 请求体带 enable_thinking=true（部分网关需要）
  bool enableThinking;

  /// 上下文开关
  bool contextOn;

  /// 上下文窗口轮数（1 轮 = 1 问 + 1 答）
  int maxHistoryRounds;

  /// 上下文装配策略 key
  String contextStrategy;

  /// 摘要范围（占位，Phase2 接入摘要生成）
  String summaryScope;

  /// 代理
  bool proxyEnabled;
  String proxyHost;
  String proxyPort;

  /// 隐私模式
  bool privacyMode;

  /// 聊天字号倍率
  double fontScale;

  // ---- 回复与发送（第 2 组）----

  /// 是否把「人设 / 系统提示词」拼进请求；关掉就是纯裸模型
  bool injectPersona;

  /// 追加在系统提示词后面的自定义指令
  String extraSystem;

  /// 括号里的内容（旁白、动作）显示成灰色
  bool bracketDim;

  /// 发送前按词表做内容过滤
  bool contentFilter;

  /// 过滤词表，逗号或换行分隔
  String filterWords;

  /// 多行文本自动拆成多条消息
  bool autoSplit;

  /// 多条消息之间的间隔（毫秒）
  int multiDelayMs;

  /// 单次最多发几条
  int maxPerSend;

  /// 上下文清洗：去掉撤回占位、空消息与完全重复的相邻消息
  bool contextClean;

  /// 额外请求参数（JSON 对象，浅合并进请求体）
  String extraParamsJson;

  // ---- 聊天小功能 ----

  /// 双击气泡复制文本
  bool doubleTapCopy;

  /// 回复生成完成时震动一下
  bool replyHaptic;

  /// 输入框上方显示字数
  bool charCount;

  // ---- 记忆注入 ----

  /// off = 不带记忆；fuzzy = 按相关度挑选；full = 带上完整记忆库
  String memoryMode;

  /// 模糊匹配的入选阈值（0 ~ 100）
  int memoryScore;

  /// 模糊模式最多带几条
  int memoryLimit;

  // ---- 联网与工具 ----

  /// 发消息时让模型自动调用 MCP 服务器 / 插件提供的工具
  bool mcpAutoCall;

  /// Tavily API Key（联网搜索）
  String tavilyKey;

  /// 局域网 OpenAI 网关
  bool gatewayOn;
  int gatewayPort;

  /// 网关访问密钥，留空表示不校验
  String gatewayKey;

  AppConfig({
    this.thinkingLevel = 'auto',
    this.showReasoning = true,
    this.compatibilityMode = false,
    this.convertTopSystem = false,
    this.disableTimeout = false,
    this.enableThinking = false,
    this.contextOn = true,
    this.maxHistoryRounds = 20,
    this.contextStrategy = 'full',
    this.summaryScope = 'all',
    this.proxyEnabled = false,
    this.proxyHost = '',
    this.proxyPort = '',
    this.privacyMode = false,
    this.fontScale = 1.0,
    this.injectPersona = true,
    this.extraSystem = '',
    this.bracketDim = false,
    this.contentFilter = false,
    this.filterWords = '',
    this.autoSplit = false,
    this.multiDelayMs = 700,
    this.maxPerSend = 5,
    this.contextClean = true,
    this.extraParamsJson = '',
    this.doubleTapCopy = true,
    this.replyHaptic = false,
    this.charCount = false,
    this.memoryMode = 'off',
    this.memoryScore = 35,
    this.memoryLimit = 5,
    this.mcpAutoCall = true,
    this.tavilyKey = '',
    this.gatewayOn = false,
    this.gatewayPort = 8080,
    this.gatewayKey = '',
  });

  Map<String, dynamic> toMap() => {
        'thinkingLevel': thinkingLevel,
        'showReasoning': showReasoning,
        'compatibilityMode': compatibilityMode,
        'convertTopSystem': convertTopSystem,
        'disableTimeout': disableTimeout,
        'enableThinking': enableThinking,
        'contextOn': contextOn,
        'maxHistoryRounds': maxHistoryRounds,
        'contextStrategy': contextStrategy,
        'summaryScope': summaryScope,
        'proxyEnabled': proxyEnabled,
        'proxyHost': proxyHost,
        'proxyPort': proxyPort,
        'privacyMode': privacyMode,
        'fontScale': fontScale,
        'injectPersona': injectPersona,
        'extraSystem': extraSystem,
        'bracketDim': bracketDim,
        'contentFilter': contentFilter,
        'filterWords': filterWords,
        'autoSplit': autoSplit,
        'multiDelayMs': multiDelayMs,
        'maxPerSend': maxPerSend,
        'contextClean': contextClean,
        'extraParamsJson': extraParamsJson,
        'doubleTapCopy': doubleTapCopy,
        'replyHaptic': replyHaptic,
        'charCount': charCount,
        'memoryMode': memoryMode,
        'memoryScore': memoryScore,
        'memoryLimit': memoryLimit,
        'mcpAutoCall': mcpAutoCall,
        'gatewayOn': gatewayOn,
        'gatewayPort': gatewayPort,
      };

  void applyMap(Map<String, dynamic> m) {
    thinkingLevel = (m['thinkingLevel'] ?? thinkingLevel).toString();
    showReasoning = _bool(m['showReasoning'], showReasoning);
    compatibilityMode = _bool(m['compatibilityMode'], compatibilityMode);
    convertTopSystem = _bool(m['convertTopSystem'], convertTopSystem);
    disableTimeout = _bool(m['disableTimeout'], disableTimeout);
    enableThinking = _bool(m['enableThinking'], enableThinking);
    contextOn = _bool(m['contextOn'], contextOn);
    maxHistoryRounds = _int(m['maxHistoryRounds'], maxHistoryRounds);
    contextStrategy = (m['contextStrategy'] ?? contextStrategy).toString();
    summaryScope = (m['summaryScope'] ?? summaryScope).toString();
    proxyEnabled = _bool(m['proxyEnabled'], proxyEnabled);
    proxyHost = (m['proxyHost'] ?? proxyHost).toString();
    proxyPort = (m['proxyPort'] ?? proxyPort).toString();
    privacyMode = _bool(m['privacyMode'], privacyMode);
    fontScale = _double(m['fontScale'], fontScale);
    injectPersona = _bool(m['injectPersona'], injectPersona);
    extraSystem = (m['extraSystem'] ?? extraSystem).toString();
    bracketDim = _bool(m['bracketDim'], bracketDim);
    contentFilter = _bool(m['contentFilter'], contentFilter);
    filterWords = (m['filterWords'] ?? filterWords).toString();
    autoSplit = _bool(m['autoSplit'], autoSplit);
    multiDelayMs = _int(m['multiDelayMs'], multiDelayMs);
    maxPerSend = _int(m['maxPerSend'], maxPerSend);
    contextClean = _bool(m['contextClean'], contextClean);
    extraParamsJson = (m['extraParamsJson'] ?? extraParamsJson).toString();
    doubleTapCopy = _bool(m['doubleTapCopy'], doubleTapCopy);
    replyHaptic = _bool(m['replyHaptic'], replyHaptic);
    charCount = _bool(m['charCount'], charCount);
    memoryMode = (m['memoryMode'] ?? memoryMode).toString();
    memoryScore = _int(m['memoryScore'], memoryScore);
    memoryLimit = _int(m['memoryLimit'], memoryLimit);
    mcpAutoCall = _bool(m['mcpAutoCall'], mcpAutoCall);
    gatewayOn = _bool(m['gatewayOn'], gatewayOn);
    gatewayPort = _int(m['gatewayPort'], gatewayPort);
  }

  /// 记忆注入方式的文字说明。
  String get memoryModeLabel => switch (memoryMode) {
        'fuzzy' => '按相关度挑选',
        'full' => '完整记忆库',
        _ => '不带入记忆',
      };

  static bool _bool(Object? v, bool fallback) => v is bool ? v : fallback;
  static int _int(Object? v, int fallback) => v is num ? v.toInt() : fallback;
  static double _double(Object? v, double fallback) =>
      v is num ? v.toDouble() : fallback;
}
