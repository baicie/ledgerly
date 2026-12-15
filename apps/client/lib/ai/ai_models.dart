import '../l10n/l10n.dart';
import 'agent/agent_loop.dart' show RunStopSignal;
import 'agent/reasoning_level.dart';
import 'chat/tool_protocol.dart';

enum InsightKind { daily, monthly }

enum AiInsightStatus { unconfigured, empty, ready, error }

enum AiPromptPreset {
  balanced,
  frugal,
  review,
  concise,
  custom;

  String get label => switch (this) {
        balanced => L10n.current.aiPromptPresetBalanced,
        frugal => L10n.current.aiPromptPresetFrugal,
        review => L10n.current.aiPromptPresetReview,
        concise => L10n.current.aiPromptPresetConcise,
        custom => L10n.current.aiPromptPresetCustom,
      };

  String get subtitle => switch (this) {
        balanced => L10n.current.aiPromptPresetBalancedSubtitle,
        frugal => L10n.current.aiPromptPresetFrugalSubtitle,
        review => L10n.current.aiPromptPresetReviewSubtitle,
        concise => L10n.current.aiPromptPresetConciseSubtitle,
        custom => L10n.current.aiPromptPresetCustomSubtitle,
      };

  static AiPromptPreset tryParse(String? raw) {
    for (final preset in AiPromptPreset.values) {
      if (preset.name == raw) return preset;
    }
    return balanced;
  }
}

enum AiProviderKind {
  deepseek,
  opencode,
  custom;

  String get label => switch (this) {
        deepseek => 'DeepSeek',
        opencode => 'OpenCode',
        custom => L10n.current.aiProviderCustom,
      };

  String get defaultBaseUrl => switch (this) {
        deepseek => 'https://api.deepseek.com',
        opencode => 'https://opencode.ai/zen/go/v1',
        custom => '',
      };

  /// Models that speak OpenAI Chat Completions. GPT/Claude on OpenCode Zen
  /// use other protocols and are left out of this preset list.
  List<String> get presetModels => switch (this) {
        deepseek => const ['deepseek-v4-flash', 'deepseek-v4-pro'],
        opencode => const [
            'deepseek-v4-flash',
            'deepseek-v4-pro',
            'glm-5.2',
            'minimax-m2.5',
            'kimi-k2.5',
            'big-pickle',
          ],
        custom => const [],
      };

  String get usageHint => switch (this) {
        deepseek => L10n.current.aiUsageHintDeepseek,
        opencode => L10n.current.aiUsageHintOpencode,
        custom => L10n.current.aiUsageHintCustom,
      };

  static AiProviderKind? tryParse(String? raw) {
    for (final kind in AiProviderKind.values) {
      if (kind.name == raw) return kind;
    }
    return null;
  }

  static AiProviderKind infer({required String baseUrl}) {
    final value = baseUrl.trim().toLowerCase();
    if (value.contains('opencode.ai')) return opencode;
    if (value.contains('deepseek') || value.isEmpty) return deepseek;
    return custom;
  }
}

enum AiWireProtocol { chatCompletions, messages, responses }

enum AiChatExecutionMode {
  confirm,
  autonomous;

  String get label => switch (this) {
        confirm => L10n.current.aiChatModeConfirm,
        autonomous => L10n.current.aiChatModeAutonomous,
      };

  String get subtitle => switch (this) {
        confirm => L10n.current.aiChatModeConfirmSubtitle,
        autonomous => L10n.current.aiChatModeAutonomousSubtitle,
      };

  static AiChatExecutionMode tryParse(String? raw) {
    for (final mode in values) {
      if (mode.name == raw) return mode;
    }
    return confirm;
  }
}

enum AiMemoryMode {
  off,
  conversation,
  book,
  allBooks;

  static const defaultMode = AiMemoryMode.book;

  String get label => switch (this) {
        off => '关闭',
        conversation => '当前对话',
        book => '当前账本',
        allBooks => '所有账本',
      };

  String get subtitle => switch (this) {
        off => '不保存长期记忆，只保留本次请求必需的数据。',
        conversation => '保存当前会话摘要，删除会话时一并删除。',
        book => '保存当前账本的分类偏好、账户别名和记账规则。',
        allBooks => '保存跨账本生效的用户偏好，需要单独开启。',
      };

  static AiMemoryMode tryParse(String? raw) {
    for (final mode in values) {
      if (mode.name == raw) return mode;
    }
    return defaultMode;
  }
}

/// Hard limits for autonomous writes. Values are kept in minor currency units
/// because the model never sees or supplies raw floating point amounts.
class AiAutonomousPolicy {
  const AiAutonomousPolicy({
    this.maxTargets = defaultMaxTargets,
    this.maxAmountMinor = defaultMaxAmountMinor,
    this.maxPlansPerTurn = defaultMaxPlansPerTurn,
    this.requireBiometricAboveMinor = defaultRequireBiometricAboveMinor,
    this.allowCreateTransaction = true,
    this.allowUpdateTransaction = true,
    this.allowUpdateBudget = true,
    this.allowUpdateCategory = false,
    this.allowUpdateAccount = false,
  });

  static const defaultMaxTargets = 20;
  static const defaultMaxAmountMinor = '1000000';
  static const defaultMaxPlansPerTurn = 3;
  static const defaultRequireBiometricAboveMinor = '500000';

  final int maxTargets;
  final String maxAmountMinor;
  final int maxPlansPerTurn;
  final String requireBiometricAboveMinor;
  final bool allowCreateTransaction;
  final bool allowUpdateTransaction;
  final bool allowUpdateBudget;
  final bool allowUpdateCategory;
  final bool allowUpdateAccount;

  BigInt get maxAmount => _positiveOrDefault(
        maxAmountMinor,
        BigInt.parse(defaultMaxAmountMinor),
      );

  BigInt get biometricAmount => _positiveOrDefault(
        requireBiometricAboveMinor,
        BigInt.parse(defaultRequireBiometricAboveMinor),
      );

  int get safeMaxTargets => maxTargets <= 0 ? defaultMaxTargets : maxTargets;

  int get safeMaxPlansPerTurn =>
      maxPlansPerTurn <= 0 ? defaultMaxPlansPerTurn : maxPlansPerTurn;

  AiAutonomousPolicy copyWith({
    int? maxTargets,
    String? maxAmountMinor,
    int? maxPlansPerTurn,
    String? requireBiometricAboveMinor,
    bool? allowCreateTransaction,
    bool? allowUpdateTransaction,
    bool? allowUpdateBudget,
    bool? allowUpdateCategory,
    bool? allowUpdateAccount,
  }) {
    return AiAutonomousPolicy(
      maxTargets: maxTargets ?? this.maxTargets,
      maxAmountMinor: maxAmountMinor ?? this.maxAmountMinor,
      maxPlansPerTurn: maxPlansPerTurn ?? this.maxPlansPerTurn,
      requireBiometricAboveMinor:
          requireBiometricAboveMinor ?? this.requireBiometricAboveMinor,
      allowCreateTransaction:
          allowCreateTransaction ?? this.allowCreateTransaction,
      allowUpdateTransaction:
          allowUpdateTransaction ?? this.allowUpdateTransaction,
      allowUpdateBudget: allowUpdateBudget ?? this.allowUpdateBudget,
      allowUpdateCategory: allowUpdateCategory ?? this.allowUpdateCategory,
      allowUpdateAccount: allowUpdateAccount ?? this.allowUpdateAccount,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'maxAutonomousTargets': safeMaxTargets,
      'maxAutonomousAmountMinor': maxAmount.toString(),
      'maxAutonomousPlansPerTurn': safeMaxPlansPerTurn,
      'requireBiometricAboveAmountMinor': biometricAmount.toString(),
      'allowAutonomousCreateTransaction': allowCreateTransaction,
      'allowAutonomousUpdateTransaction': allowUpdateTransaction,
      'allowAutonomousUpdateBudget': allowUpdateBudget,
      'allowAutonomousUpdateCategory': allowUpdateCategory,
      'allowAutonomousUpdateAccount': allowUpdateAccount,
    };
  }

  static AiAutonomousPolicy fromJson(Map<String, dynamic> json) {
    return AiAutonomousPolicy(
      maxTargets:
          _asPositiveInt(json['maxAutonomousTargets']) ?? defaultMaxTargets,
      maxAmountMinor: _asPositiveMinor(json['maxAutonomousAmountMinor']) ??
          defaultMaxAmountMinor,
      maxPlansPerTurn: _asPositiveInt(json['maxAutonomousPlansPerTurn']) ??
          defaultMaxPlansPerTurn,
      requireBiometricAboveMinor:
          _asPositiveMinor(json['requireBiometricAboveAmountMinor']) ??
              defaultRequireBiometricAboveMinor,
      allowCreateTransaction:
          _asBool(json['allowAutonomousCreateTransaction']) ?? true,
      allowUpdateTransaction:
          _asBool(json['allowAutonomousUpdateTransaction']) ?? true,
      allowUpdateBudget: _asBool(json['allowAutonomousUpdateBudget']) ?? true,
      allowUpdateCategory:
          _asBool(json['allowAutonomousUpdateCategory']) ?? false,
      allowUpdateAccount:
          _asBool(json['allowAutonomousUpdateAccount']) ?? false,
    );
  }
}

class AiSettings {
  const AiSettings({
    required this.apiKey,
    required this.baseUrl,
    required this.model,
    required this.autoGenerate,
    this.provider = AiProviderKind.deepseek,
    this.promptPreset = AiPromptPreset.balanced,
    this.customSystemPrompt = '',
    this.chatExecutionMode = AiChatExecutionMode.confirm,
    this.memoryMode = AiMemoryMode.book,
    AiReasoningLevel? reasoningLevel,
    this.policy = const AiAutonomousPolicy(),
  }) : _reasoningLevel = reasoningLevel;

  static const defaultBaseUrl = 'https://api.deepseek.com';
  static const defaultModel = 'deepseek-v4-flash';
  static const promptVersionPrefix = 'spend-insight.v2';

  static const unset = AiSettings(
    apiKey: '',
    baseUrl: defaultBaseUrl,
    model: defaultModel,
    autoGenerate: true,
    provider: AiProviderKind.deepseek,
  );

  final String apiKey;
  final String baseUrl;
  final String model;
  final bool autoGenerate;
  final AiProviderKind provider;
  final AiPromptPreset promptPreset;
  final String customSystemPrompt;
  final AiChatExecutionMode chatExecutionMode;
  final AiMemoryMode memoryMode;
  final AiReasoningLevel? _reasoningLevel;
  final AiAutonomousPolicy policy;

  bool get isConfigured => apiKey.trim().isNotEmpty;
  bool get isAutonomous => chatExecutionMode == AiChatExecutionMode.autonomous;

  AiReasoningLevel get reasoningLevel =>
      _reasoningLevel ?? AiReasoningLevel.defaultLevel;

  bool get hasExplicitReasoningLevel => _reasoningLevel != null;

  /// Keeps the historical 12-round budget for callers that have not opted into
  /// the reasoning setting yet, while persisted settings use the spec budget.
  int get effectiveMaxToolRounds => reasoningLevel.maxToolRounds;

  Duration get effectiveReasoningTimeout => reasoningLevel.timeout;

  String get resolvedPromptVersion {
    if (promptPreset == AiPromptPreset.custom) {
      return '$promptVersionPrefix:custom:${fnv1aHex(customSystemPrompt.trim())}';
    }
    return '$promptVersionPrefix:${promptPreset.name}';
  }

  List<String> get presetModels => provider.presetModels;

  bool get usesDeepSeekThinking {
    final host = origin.host.toLowerCase();
    return host == 'api.deepseek.com' || host.endsWith('.deepseek.com');
  }

  bool get usesOpenCode {
    final host = origin.host.toLowerCase();
    return provider == AiProviderKind.opencode ||
        host == 'opencode.ai' ||
        host.endsWith('.opencode.ai');
  }

  AiWireProtocol get wireProtocol {
    if (!usesOpenCode) return AiWireProtocol.chatCompletions;
    final selectedModel = model.trim().toLowerCase();
    if (selectedModel.contains('minimax') || selectedModel.startsWith('qwen')) {
      return AiWireProtocol.messages;
    }
    if (selectedModel.contains('gpt') || selectedModel.startsWith('grok')) {
      return AiWireProtocol.responses;
    }
    return AiWireProtocol.chatCompletions;
  }

  Uri get origin {
    return Uri.parse(normalizedBaseUrl);
  }

  String get fallbackBaseUrl {
    final fallback = provider.defaultBaseUrl;
    return fallback.isEmpty ? defaultBaseUrl : fallback;
  }

  String get normalizedBaseUrl {
    final value = baseUrl.trim();
    if (value.isEmpty) return fallbackBaseUrl;
    return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
  }

  static String? validateBaseUrl(
    String raw, {
    AiProviderKind provider = AiProviderKind.deepseek,
  }) {
    final fallback = provider.defaultBaseUrl.isEmpty
        ? defaultBaseUrl
        : provider.defaultBaseUrl;
    final value = raw.trim().isEmpty
        ? (provider == AiProviderKind.custom ? '' : fallback)
        : raw.trim();
    final uri = Uri.tryParse(value);
    if (value.isEmpty ||
        uri == null ||
        !uri.hasScheme ||
        !uri.hasAuthority ||
        !const {'http', 'https'}.contains(uri.scheme.toLowerCase())) {
      return L10n.current.invalidHttpUrl;
    }
    if (uri.userInfo.isNotEmpty) {
      return L10n.current.urlMustNotIncludeCredentials;
    }
    return null;
  }

  AiSettings withProvider(AiProviderKind next) {
    if (next == provider) return this;
    final nextUrl =
        next == AiProviderKind.custom ? normalizedBaseUrl : next.defaultBaseUrl;
    final nextModel = next.presetModels.contains(model)
        ? model
        : (next.presetModels.isNotEmpty ? next.presetModels.first : model);
    return copyWith(provider: next, baseUrl: nextUrl, model: nextModel);
  }

  AiSettings copyWith({
    String? apiKey,
    String? baseUrl,
    String? model,
    bool? autoGenerate,
    AiProviderKind? provider,
    AiPromptPreset? promptPreset,
    String? customSystemPrompt,
    AiChatExecutionMode? chatExecutionMode,
    AiMemoryMode? memoryMode,
    AiReasoningLevel? reasoningLevel,
    bool clearReasoningLevel = false,
    AiAutonomousPolicy? policy,
  }) {
    return AiSettings(
      apiKey: apiKey ?? this.apiKey,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      autoGenerate: autoGenerate ?? this.autoGenerate,
      provider: provider ?? this.provider,
      promptPreset: promptPreset ?? this.promptPreset,
      customSystemPrompt: customSystemPrompt ?? this.customSystemPrompt,
      chatExecutionMode: chatExecutionMode ?? this.chatExecutionMode,
      memoryMode: memoryMode ?? this.memoryMode,
      reasoningLevel:
          clearReasoningLevel ? null : (reasoningLevel ?? _reasoningLevel),
      policy: policy ?? this.policy,
    );
  }
}

BigInt _positiveOrDefault(String raw, BigInt fallback) {
  final parsed = BigInt.tryParse(raw.trim());
  return parsed == null || parsed <= BigInt.zero ? fallback : parsed;
}

int? _asPositiveInt(Object? raw) {
  final parsed = int.tryParse(raw?.toString() ?? '');
  return parsed == null || parsed <= 0 ? null : parsed;
}

String? _asPositiveMinor(Object? raw) {
  final parsed = BigInt.tryParse(raw?.toString().trim() ?? '');
  return parsed == null || parsed <= BigInt.zero ? null : parsed.toString();
}

bool? _asBool(Object? raw) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  return null;
}

String fnv1aHex(String value) {
  var hash = 2166136261;
  for (final code in value.codeUnits) {
    hash ^= code;
    hash = (hash * 16777619) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

class AiChatRequest {
  const AiChatRequest({
    required this.settings,
    required this.systemPrompt,
    required this.userPrompt,
    this.sessionId,
    this.reasoningLevel,
    this.timeout,
    this.protocolSession,
    this.streaming = false,
    this.maxRequestBytes,
    this.stopSignal,
    this.onAnswerDelta,
  });

  final AiSettings settings;
  final String systemPrompt;
  final String userPrompt;
  final String? sessionId;
  final AiReasoningLevel? reasoningLevel;
  final Duration? timeout;

  /// Optional single-turn native tool protocol session. Insight requests and
  /// connection tests leave this null and never send tool definitions.
  final ToolProtocolSession? protocolSession;

  /// Requests a transport-level stream when the session still allows it.
  final bool streaming;

  /// Hard cap for the final serialized request body in UTF-8 bytes.
  final int? maxRequestBytes;

  /// Cancels the in-flight request when the run is stopped.
  final RunStopSignal? stopSignal;

  /// Receives final-text deltas. Tool-capable stages are buffered by the
  /// transport and never invoke this callback.
  final void Function(String delta)? onAnswerDelta;
}

class AiChatResult {
  const AiChatResult({
    required this.text,
    this.promptTokens,
    this.completionTokens,
    this.toolCalls = const [],
    this.requestBytes,
  });

  final String text;
  final int? promptTokens;
  final int? completionTokens;
  final List<ToolCall> toolCalls;

  /// Total serialized request bytes used by this completion, including any
  /// internal capability-fallback retry.
  final int? requestBytes;

  bool get hasToolCalls => toolCalls.isNotEmpty;
}

class AiInsightContent {
  const AiInsightContent({
    required this.headline,
    required this.highlights,
    required this.advice,
  });

  final String headline;
  final List<String> highlights;
  final List<String> advice;
}

class AiInsightView {
  const AiInsightView({
    required this.status,
    required this.kind,
    this.periodKey,
    this.periodLabel,
    this.headline,
    this.highlights = const [],
    this.advice = const [],
    this.errorMessage,
    this.model,
    this.promptTokens,
    this.completionTokens,
    this.generatedAt,
    this.stale = false,
  });

  const AiInsightView.unconfigured({required InsightKind kind})
      : this(status: AiInsightStatus.unconfigured, kind: kind);

  final AiInsightStatus status;
  final InsightKind kind;
  final String? periodKey;
  final String? periodLabel;
  final String? headline;
  final List<String> highlights;
  final List<String> advice;
  final String? errorMessage;
  final String? model;
  final int? promptTokens;
  final int? completionTokens;
  final DateTime? generatedAt;
  final bool stale;

  bool get canGenerate => status != AiInsightStatus.unconfigured;
}
