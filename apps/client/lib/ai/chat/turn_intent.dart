/// The user's primary intent for a single chat turn.
enum TurnIntentKind {
  read,
  preview,
  write,
  destructive,
  continuation,
  memorySave,
  memoryForget,
  clarify,
  hypothetical,
}

/// Minimal chat roles needed to resolve continuations without depending on the
/// persistence layer's message model.
enum TurnIntentRole {
  user,
  assistant,
  tool,
}

/// Immutable history data consumed by [TurnIntentClassifier].
class TurnIntentHistoryEntry {
  const TurnIntentHistoryEntry({
    required this.role,
    required this.content,
    this.hasAmbiguousCandidates = false,
    this.hasActionPlanId = false,
    this.toolNames = const [],
  });

  final TurnIntentRole role;
  final String content;
  final bool hasAmbiguousCandidates;
  final bool hasActionPlanId;
  final List<String> toolNames;

  bool get isUser => role == TurnIntentRole.user;
}

/// Context inherited by candidate selection, affirmative replies and other
/// continuations. It preserves the original write intent so autonomous mode
/// cannot be bypassed by a short "确认" message.
class AiContinuationContext {
  const AiContinuationContext({
    required this.previousIntent,
    required this.previousTool,
    required this.previousQuestion,
    required this.candidateReference,
  });

  final TurnIntentKind previousIntent;
  final String previousTool;
  final String previousQuestion;
  final String? candidateReference;
}

/// Explicit, immutable intent for a chat turn.
class TurnIntent {
  const TurnIntent({
    required this.kind,
    required this.effectiveText,
    this.candidateReference,
    this.previousIntent,
    this.previousTool,
    this.previousQuestion,
    this.hypothetical = false,
    bool? hasWriteIntent,
    bool? hasDestructiveIntent,
  })  : hasWriteIntent = hasWriteIntent ??
            (kind == TurnIntentKind.write ||
                kind == TurnIntentKind.destructive),
        hasDestructiveIntent =
            hasDestructiveIntent ?? kind == TurnIntentKind.destructive;

  final TurnIntentKind kind;

  /// The request text that should be matched against an action plan.
  ///
  /// For continuations this is the original request, not just "确认" or a
  /// candidate id.
  final String effectiveText;

  final String? candidateReference;
  final TurnIntentKind? previousIntent;
  final String? previousTool;
  final String? previousQuestion;
  final bool hypothetical;
  final bool hasWriteIntent;
  final bool hasDestructiveIntent;

  bool get isContinuation => kind == TurnIntentKind.continuation;
  bool get isDestructive =>
      kind == TurnIntentKind.destructive || hasDestructiveIntent;

  bool get isMemoryWrite =>
      kind == TurnIntentKind.memorySave || kind == TurnIntentKind.memoryForget;

  bool get isClarify => kind == TurnIntentKind.clarify;

  AiContinuationContext? get continuationContext {
    if (kind != TurnIntentKind.continuation) return null;
    return AiContinuationContext(
      previousIntent: previousIntent ?? TurnIntentKind.read,
      previousTool: previousTool ?? '',
      previousQuestion: previousQuestion ?? effectiveText,
      candidateReference: candidateReference,
    );
  }
}

/// A plan-shaped view used by [ActionPolicy].
///
/// ChatService can adapt its persisted plan to this interface without making
/// the intent model depend on the action-plan storage model.
abstract interface class AiActionPlanLike {
  String get typeWireName;
  String get typeName;
  int get targetCount;
  bool get isDestructive;
}

/// Optional plan details used by policy checks without forcing every legacy
/// test double to implement the richer plan surface.
abstract interface class AiActionPlanPolicyView {
  int get amountMinor;
}

/// Optional complexity details used by fast-mode safety limits.
///
/// Implementations that cannot expose these details still get the target-count
/// and plan-type checks.
abstract interface class AiActionPlanComplexityView {
  Set<String> get entityNames;

  Set<String> get transactionKinds;
}

/// Optional view exposing the maximum value affected by a plan.
abstract interface class AiActionPlanSafetyAmountView {
  int get safetyAmountMinor;
}

enum AiRiskLevel {
  low,
  medium,
  high,
  critical;
}

class AiPolicyDecision {
  const AiPolicyDecision({
    required this.allowed,
    required this.requiresConfirmation,
    required this.requiresBiometric,
    required this.reason,
    required this.risk,
    required this.autoExecute,
  });

  final bool allowed;
  final bool requiresConfirmation;
  final bool requiresBiometric;
  final String reason;
  final AiRiskLevel risk;
  final bool autoExecute;
}

/// Classifies a user turn into explicit read, preview, write, destructive or
/// continuation intent.
class TurnIntentClassifier {
  const TurnIntentClassifier();

  static const Set<String> _affirmativeReplies = {
    '可以',
    '可以执行',
    '好',
    '好的',
    '行',
    '没问题',
    '确认',
    '确认执行',
    '确认修改',
    '确认删除',
    '继续',
    '继续吧',
    '继续修改',
    '是的',
    '对',
    '嗯',
    '执行',
    '执行吧',
    '开始执行',
    '同意',
    '全部',
    '都改',
    '全改',
    'ok',
    'okay',
    'yes',
    'y',
    'proceed',
    'goahead',
  };

  static const List<String> _hypotheticalMarkers = [
    '如果',
    '假如',
    '假设',
    '若是',
    '会怎样',
    '会怎么样',
    'whatif',
  ];

  static const List<String> _questionOrAnalysisMarkers = [
    '哪些',
    '哪个',
    '哪种',
    '是否',
    '要不要',
    '能不能',
    '可不可以',
    '会不会',
    '有没有',
    '怎么',
    '如何',
    '为什么',
    '什么',
    '多少',
    '分析',
    '建议',
    '解释',
    '说明',
    '介绍',
    '告诉我',
    '区别',
    '含义',
    '教程',
    '步骤',
    '注意事项',
    '影响',
    '效果',
    '后果',
    '比较好',
    '最佳实践',
    '推荐',
    '看看',
    '看一下',
    '查一下',
    '检查',
    "don't",
    'donot',
    'whatif',
    'which',
    'whether',
    'how',
    'should',
    'would',
    'advice',
    'analyze',
    'analyse',
  ];

  static const List<String> _negationMarkers = [
    '不要',
    '不用',
    '无需',
    '不必',
    '不需要',
    '先别',
    '暂时别',
    '暂时不',
    '暂时不要',
    '先不要',
    '先不',
    '暂不',
    '不要保存',
    '不保存',
    '不要执行',
    '不执行',
    '不要写入',
    '不写入',
    '不要修改',
    '不修改',
    '不要添加',
    '不添加',
    '不要删除',
    '不删除',
    '不要记录',
    '不记录',
    'donot',
  ];

  static const List<String> _previewMarkers = [
    '先看看',
    '先看一下',
    '先查一下',
    '先预览',
    '预览',
    '预览一下',
    '生成计划',
    '生成修改计划',
    '生成一份修改计划',
    '只生成',
    '仅生成',
    '只列出',
    '仅列出',
    '列出方案',
    '列出修改',
    '不要执行',
    '不执行',
    '先不执行',
    '别执行',
    '先别执行',
    '暂不执行',
    '只看不动',
    'dryrun',
    'preview',
    'planonly',
    "don'texecute",
    'donotexecute',
    'withoutexecuting',
  ];

  static const List<String> _writeEntities = [
    '交易',
    '流水',
    '支出',
    '收入',
    '账目',
    '预算',
    '额度',
    '分类',
    '种类',
    '账户',
    '账号',
    '银行卡',
    '卡号',
    '周期',
    '定期',
    '规则',
    '商户',
    '商家',
    '附件',
    '图片',
    '文件',
    '备注',
    '描述',
    '金额',
    '日期',
    '标题',
    '午餐',
    '晚餐',
    '早餐',
    '餐饮',
    '交通',
    '购物',
    '工资',
    '转账',
    '元',
    '¥',
    '￥',
    'transaction',
    'expense',
    'income',
    'budget',
    'category',
    'account',
    'merchant',
    'attachment',
    'amount',
    'note',
    'description',
    'date',
    'recurring',
    'rule',
  ];

  static final RegExp _candidateContinuationPattern = RegExp(
    r'^\s*使用\s*(candidate-[A-Za-z0-9_-]+)\s*继续刚才的修改请求\s*'
    r'[。.!！]?\s*$',
    caseSensitive: false,
  );

  static final RegExp _chineseWriteVerbPattern = RegExp(
    r'(改|修改|更改|更新|调整|设置|新增|添加|创建|新建|建立|编辑|删除|删掉|'
    r'移除|去掉|记录|记一笔|记下|换成|转为|增加|提高|调高|启用|停用|'
    r'绑定|解绑|重命名|改名|合并|拆分|清空)',
  );

  static final RegExp _englishWriteVerbPattern = RegExp(
    r'\b(add|create|update|change|set|delete|remove|record|rename|'
    r'increase|adjust|edit|clear)\b',
    caseSensitive: false,
  );

  static final RegExp _masterDataWritePattern = RegExp(
    r'(修改|更改|更新|调整|设置|新增|添加|创建|新建|建立|编辑|删除|删掉|'
    r'移除|去掉|重命名|改名|合并|清空).{0,12}'
    r'(分类|种类|账户|账号|预算|额度|商户|规则|周期)',
  );

  static final RegExp _destructivePattern = RegExp(
    r'(?:删除|删掉|删了|移除|去掉|清空|清除|delete|remove|clear|erase)'
    r'.{0,16}(?:交易|流水|支出|收入|账目|预算|额度|分类|种类|账户|账号|'
    r'银行卡|周期规则|周期任务|周期|定期规则|自动扣款|订阅|商户|商家|'
    r'附件|图片|文件)|'
    r'(?:交易|流水|支出|收入|账目|预算|额度|分类|种类|账户|账号|银行卡|'
    r'周期规则|周期任务|周期|定期规则|自动扣款|订阅|商户|商家|附件|图片|'
    r'文件).{0,12}(?:删除|删掉|删了|移除|去掉|清空|清除|delete|remove|'
    r'clear|erase)',
    caseSensitive: false,
  );

  static final RegExp _bareDestructivePattern = RegExp(
    r'^(?:请|帮我|给我|直接)?(?:删除|删掉|移除|清空|清除)(?:吧|掉|了)?$',
  );

  static final RegExp _demonstrativeDestructivePattern = RegExp(
    r'(?:删除|删掉|移除|清空|清除|去掉).{0,4}'
    r'(?:这笔|这条|这个|那笔|那条|那个|这些|那些|全部|所有|它|它们)|'
    r'(?:这笔|这条|这个|那笔|那条|那个|这些|那些|全部|所有|它|它们)'
    r'.{0,4}(?:删除|删掉|移除|清空|清除|去掉)',
  );

  static final RegExp _amountPattern = RegExp(
    r'(?:¥|￥|\d+(?:\.\d{1,2})?\s*元|人民币)',
  );

  /// Classifies [question] using prior user turns to resolve continuations.
  TurnIntent classify({
    required String question,
    List<TurnIntentHistoryEntry> history = const [],
  }) {
    final text = question.trim();
    final candidateReference = _candidateReference(text);
    final isContinuation =
        candidateReference != null || _isAffirmativeReply(text);
    if (isContinuation) {
      final origin = _continuationOrigin(history);
      if (origin == null) {
        return TurnIntent(
          kind: TurnIntentKind.continuation,
          effectiveText: text,
          candidateReference: candidateReference,
        );
      }
      final inherited = _classifyDirect(origin.content);
      String? previousTool;
      for (final entry in history.reversed) {
        if (entry.toolNames.isNotEmpty) {
          previousTool = entry.toolNames.last;
          break;
        }
      }
      return TurnIntent(
        kind: TurnIntentKind.continuation,
        effectiveText: origin.content.trim(),
        candidateReference: candidateReference,
        previousIntent: inherited.kind,
        previousTool: previousTool,
        previousQuestion: origin.content.trim(),
        hypothetical: inherited.hypothetical,
        hasWriteIntent: inherited.hasWriteIntent,
        hasDestructiveIntent: inherited.hasDestructiveIntent,
      );
    }
    return _classifyDirect(text);
  }

  TurnIntent _classifyDirect(String question) {
    final text = question.trim();
    if (text.isEmpty) {
      return const TurnIntent(
        kind: TurnIntentKind.read,
        effectiveText: '',
      );
    }

    final lower = text.toLowerCase();
    final compact = _compact(lower);
    if (_isMemoryForget(lower)) {
      return TurnIntent(
        kind: TurnIntentKind.memoryForget,
        effectiveText: text,
        hasWriteIntent: true,
      );
    }
    if (_isMemorySave(lower)) {
      return TurnIntent(
        kind: TurnIntentKind.memorySave,
        effectiveText: text,
        hasWriteIntent: true,
      );
    }
    if (_containsAny(lower, _hypotheticalMarkers)) {
      return TurnIntent(
        kind: TurnIntentKind.read,
        effectiveText: text,
        hypothetical: true,
      );
    }

    final isPreview = _isPreviewRequest(lower, compact);
    if (isPreview) {
      return TurnIntent(
        kind: TurnIntentKind.preview,
        effectiveText: text,
        hasWriteIntent: false,
        hasDestructiveIntent: _hasDestructiveIntent(lower),
      );
    }

    final writeClauses = _writeClauses(lower);
    final trailingQuestion =
        RegExp(r'[?？]\s*$|(?:吗|呢|么)\s*[。.!！]*\s*$').hasMatch(lower);
    final wholeNegated =
        _containsAny(lower, _negationMarkers) || _hasBareNegation(lower);
    final mixedWriteThenRead = !wholeNegated &&
        !trailingQuestion &&
        _isWriteThenRead(lower, writeClauses);
    final destructive =
        _hasDestructiveIntent(lower) && !wholeNegated && !trailingQuestion;
    // Only an explicit write clause followed by an independent read clause may
    // keep write intent; questions, negations and analysis stay read-only.
    if (_isReadOnlyQuestionOrAnalysis(lower) && !mixedWriteThenRead) {
      return TurnIntent(kind: TurnIntentKind.read, effectiveText: text);
    }

    if (destructive) {
      return TurnIntent(
        kind: TurnIntentKind.destructive,
        effectiveText: text,
        hasWriteIntent: true,
        hasDestructiveIntent: true,
      );
    }
    if (writeClauses.isNotEmpty) {
      return TurnIntent(
        kind: TurnIntentKind.write,
        effectiveText: text,
        hasWriteIntent: true,
        hasDestructiveIntent: false,
      );
    }
    return TurnIntent(kind: TurnIntentKind.read, effectiveText: text);
  }

  TurnIntentHistoryEntry? _continuationOrigin(
    List<TurnIntentHistoryEntry> history,
  ) {
    for (final entry in history.reversed) {
      if (!entry.isUser) continue;
      final content = entry.content.trim();
      if (content.isEmpty) continue;
      if (_candidateReference(content) != null) continue;
      if (_isAffirmativeReply(content)) continue;
      return entry;
    }
    return null;
  }

  String? _candidateReference(String text) {
    return _candidateContinuationPattern.firstMatch(text)?.group(1);
  }

  bool _isAffirmativeReply(String text) {
    return _affirmativeReplies.contains(_compact(text));
  }

  bool _isPreviewRequest(String lower, String compact) {
    if (_containsAny(compact, _previewMarkers) ||
        _containsAny(lower, _previewMarkers)) {
      return true;
    }
    if (RegExp(r'(生成|给出|做|出).{0,10}(修改)?(计划|预览)').hasMatch(compact)) {
      return true;
    }
    return RegExp(r'(先|仅|只).{0,8}(看看|查看|预览)').hasMatch(compact);
  }

  bool _isMemorySave(String lower) {
    return _containsAny(lower, const [
      '记住',
      '记下来',
      '记得以后',
      '以后都',
      '以后默认',
      '帮我记住',
      'rememberthis',
      'rememberthat',
      'fromnowon',
    ]);
  }

  bool _isMemoryForget(String lower) {
    if (_containsAny(lower, const [
      '忘掉',
      '忘记',
      '删除记忆',
      '清除记忆',
      'forgetthis',
      'forgetthat',
      'forgetmypreference',
    ])) {
      return true;
    }
    const memoryContext = [
      '记忆',
      '偏好',
      '习惯',
      '默认',
      '以后',
      '规则',
      '信息',
      '设置',
    ];
    if (!_containsAny(lower, memoryContext)) return false;
    return _containsAny(lower, const [
      '不要再记',
      '别记',
      '不要记住',
    ]);
  }

  bool _isReadOnlyQuestionOrAnalysis(String lower) {
    if (_containsAny(lower, _questionOrAnalysisMarkers)) return true;
    if (_containsAny(lower, _negationMarkers)) return true;
    if (_hasBareNegation(lower)) return true;
    if (RegExp(r'[?？]\s*$').hasMatch(lower)) return true;
    return RegExp(r'(?:吗|呢|么)\s*[。.!！]?\s*$').hasMatch(lower);
  }

  bool _hasDestructiveIntent(String lower) {
    if (RegExp(r'(撤销|恢复|取消)(删除|移除)').hasMatch(lower)) {
      return false;
    }
    return _destructivePattern.hasMatch(lower) ||
        _bareDestructivePattern.hasMatch(_compact(lower)) ||
        _demonstrativeDestructivePattern.hasMatch(lower);
  }

  bool _hasBareNegation(String lower) {
    return RegExp(r'(?:^|[\s，。；,;])别(?:保存|执行|写入|修改|改|删|删除|'
            r'添加|记录|记|动|操作)')
        .hasMatch(lower);
  }

  List<String> _rawClauses(String lower) {
    return [
      for (final clause in lower.split(RegExp(
        r'[，,。;；!！?？\n]+|(?:然后|接着|并且|同时|另外|最后)',
      )))
        if (clause.trim().isNotEmpty) clause.trim(),
    ];
  }

  bool _isWriteThenRead(String lower, List<String> writeClauses) {
    if (writeClauses.isEmpty) return false;
    final clauses = _rawClauses(lower);
    if (clauses.length < 2) return false;
    var writeSeen = false;
    for (final clause in clauses) {
      if (writeClauses.contains(clause)) {
        writeSeen = true;
        continue;
      }
      if (writeSeen && _isAffirmativeQueryClause(clause)) return true;
    }
    return false;
  }

  bool _isAffirmativeQueryClause(String clause) {
    if (_containsAny(clause, _negationMarkers)) return false;
    if (_hasBareNegation(clause)) return false;
    return _containsAny(clause, _questionOrAnalysisMarkers);
  }

  List<String> _writeClauses(String lower) {
    final clauses = <String>[];
    for (final text in _rawClauses(lower)) {
      if (_containsAny(text, _negationMarkers)) continue;
      if (_hasBareNegation(text)) continue;
      if (_containsAny(text, _hypotheticalMarkers)) continue;
      if (_isPreviewRequest(text, _compact(text))) continue;
      if (_isReadOnlyQuestionOrAnalysis(text)) continue;
      if (!_hasWriteIntent(text, _compact(text))) continue;
      clauses.add(text);
    }
    return clauses;
  }

  bool _hasWriteIntent(String lower, String compact) {
    final hasVerb = _chineseWriteVerbPattern.hasMatch(lower) ||
        _englishWriteVerbPattern.hasMatch(lower);
    if (!hasVerb) return false;
    return _containsAny(lower, _writeEntities) ||
        _amountPattern.hasMatch(lower) ||
        _containsAny(compact, const [
          '记一笔',
          '记下',
          '记录一笔',
          'recorda',
          'adda',
        ]);
  }

  String _compact(String value) {
    return value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s，。！!、,.?？:：;；]+'), '');
  }

  bool _containsAny(String text, List<String> values) {
    return values.any(text.contains);
  }
}

/// Returns a public reason when fast reasoning would have to accept a plan
/// that is too broad for its small, single-target safety envelope.
String? fastReasoningPlanRejection(
  AiActionPlanLike plan, {
  required bool allowsComplexBatch,
}) {
  if (allowsComplexBatch) return null;
  final type = '${plan.typeWireName} ${plan.typeName}'.toLowerCase();
  if (plan.targetCount > 1 || type.contains('batch')) {
    return '快速档不支持多目标批量修改。请缩小到单笔交易，或切换到标准及以上档位。';
  }
  if (type.contains('merge') || type.contains('cross_entity')) {
    return '快速档不支持跨实体合并。请切换到标准及以上档位后重试。';
  }
  final complexity = plan is AiActionPlanComplexityView
      ? plan as AiActionPlanComplexityView
      : null;
  if (complexity != null) {
    if (complexity.entityNames.length > 1) {
      return '快速档不支持跨实体批量计划。请缩小范围或切换档位。';
    }
    if (complexity.transactionKinds.any(
      const {'adjustment', 'split_expense', 'refund'}.contains,
    )) {
      return '快速档不支持拆分、退款或调整分录。请切换到标准及以上档位。';
    }
  }
  return null;
}

/// Whether a confirmation card must verify the user's identity before calling
/// the executor. Destructive plans always use the normal card confirmation;
/// configured value thresholds additionally require biometric verification.
bool planRequiresBiometricConfirmation(
  AiActionPlanPolicyView plan,
  AiPolicyLimits limits,
) {
  final threshold = limits.requireBiometricAboveMinor;
  if (threshold <= 0) return false;
  final amount = plan is AiActionPlanSafetyAmountView
      ? (plan as AiActionPlanSafetyAmountView).safetyAmountMinor
      : plan.amountMinor;
  return amount > threshold;
}

/// Decides whether an action plan may be executed without another confirmation.
class ActionPolicy {
  const ActionPolicy({
    required this.autonomous,
    this.maxAutonomousTargetCount = defaultMaxAutonomousTargetCount,
    this.policy = const AiPolicyLimits(),
    this.plansThisTurn = 0,
  });

  static const int defaultMaxAutonomousTargetCount = 20;

  final bool autonomous;
  final int maxAutonomousTargetCount;
  final AiPolicyLimits policy;
  final int plansThisTurn;

  bool allowsAutoExecute(TurnIntent intent, AiActionPlanLike plan) {
    return decide(intent, plan).autoExecute;
  }

  /// Rechecks permissions at dispatch time without re-evaluating intent text.
  String? autonomousPermissionRejection(AiActionPlanLike plan) {
    if (!autonomous) return '自主模式已关闭，本轮没有写入账本。请在计划卡片中确认。';
    if (plan.isDestructive || _requiresManualConfirmation(plan)) {
      return '删除或覆盖操作必须由用户确认。';
    }
    if (plan.targetCount <= 0) return '计划没有可执行目标。';
    final targetLimit =
        policy.maxTargets > 0 ? policy.maxTargets : maxAutonomousTargetCount;
    if (plan.targetCount > targetLimit) {
      return '目标数量超过自主执行上限（$targetLimit）。';
    }
    if (plansThisTurn >= policy.maxPlansPerTurn) {
      return '本轮自主执行计划数已达上限。';
    }
    if (!_isAutonomousTypeAllowed(plan)) return '该实体类型未开启自主更新。';
    final amount = plan is AiActionPlanSafetyAmountView
        ? (plan as AiActionPlanSafetyAmountView).safetyAmountMinor
        : plan is AiActionPlanPolicyView
            ? (plan as AiActionPlanPolicyView).amountMinor
            : 0;
    if (amount > 0 && amount > policy.maxAmountMinor) {
      return '金额超过自主执行上限。';
    }
    if (amount > 0 && amount > policy.requireBiometricAboveMinor) {
      return '金额超过自主执行上限，需要确认或生物识别。';
    }
    if (_riskForPlan(plan) == AiRiskLevel.critical) {
      return '高风险操作始终需要确认。';
    }
    return null;
  }

  AiPolicyDecision decide(TurnIntent intent, AiActionPlanLike plan) {
    final risk = _riskForPlan(plan);
    final destructive = intent.hasDestructiveIntent ||
        plan.isDestructive ||
        _isDestructivePlan(plan) ||
        _requiresManualConfirmation(plan);
    final effectiveRisk = destructive ? AiRiskLevel.critical : risk;
    if (!autonomous) {
      return AiPolicyDecision(
        allowed: true,
        requiresConfirmation: true,
        requiresBiometric: false,
        reason: '当前为每次确认模式。',
        risk: effectiveRisk,
        autoExecute: false,
      );
    }
    if (intent.kind != TurnIntentKind.write &&
        intent.kind != TurnIntentKind.continuation) {
      return _reject('当前消息不是明确的写入请求。', effectiveRisk);
    }
    if (!intent.hasWriteIntent) {
      return _reject('当前消息没有继承明确的写意图。', effectiveRisk);
    }
    if (destructive) {
      return _reject('删除或覆盖操作必须由用户确认。', effectiveRisk);
    }
    if (plan.targetCount <= 0) {
      return _reject('计划没有可执行目标。', effectiveRisk);
    }
    final targetLimit =
        policy.maxTargets > 0 ? policy.maxTargets : maxAutonomousTargetCount;
    if (plan.targetCount > targetLimit) {
      return _reject(
        '目标数量超过自主执行上限（$targetLimit）。',
        effectiveRisk,
      );
    }
    if (plansThisTurn >= policy.maxPlansPerTurn) {
      return _reject('本轮自主执行计划数已达上限。', effectiveRisk);
    }
    if (!_isAutonomousTypeAllowed(plan)) {
      return _reject('该实体类型未开启自主更新。', effectiveRisk);
    }
    if (!_matchesPlanEntity(intent.effectiveText, plan)) {
      return _reject('修改目标与用户请求不一致。', effectiveRisk);
    }
    final amount = plan is AiActionPlanSafetyAmountView
        ? (plan as AiActionPlanSafetyAmountView).safetyAmountMinor
        : plan is AiActionPlanPolicyView
            ? (plan as AiActionPlanPolicyView).amountMinor
            : 0;
    if (amount > 0 && amount > policy.maxAmountMinor) {
      return _reject('金额超过自主执行上限。', effectiveRisk);
    }
    if (amount > 0 && amount > policy.requireBiometricAboveMinor) {
      return AiPolicyDecision(
        allowed: true,
        requiresConfirmation: true,
        requiresBiometric: true,
        reason: '金额超过自主执行上限，需要确认或生物识别。',
        risk: effectiveRisk,
        autoExecute: false,
      );
    }
    if (effectiveRisk == AiRiskLevel.critical) {
      return _reject('高风险操作始终需要确认。', effectiveRisk);
    }
    return AiPolicyDecision(
      allowed: true,
      requiresConfirmation: false,
      requiresBiometric: false,
      reason: '符合自主执行策略。',
      risk: effectiveRisk,
      autoExecute: true,
    );
  }

  AiPolicyDecision _reject(String reason, AiRiskLevel risk) {
    return AiPolicyDecision(
      allowed: false,
      requiresConfirmation: true,
      requiresBiometric: risk == AiRiskLevel.critical,
      reason: reason,
      risk: risk,
      autoExecute: false,
    );
  }

  bool _isAutonomousTypeAllowed(AiActionPlanLike plan) {
    final entity = _planEntity(plan);
    final type = '${plan.typeWireName} ${plan.typeName}'.toLowerCase();
    final isCreate = type.contains('create');
    return switch (entity) {
      _ActionPlanEntity.transaction => isCreate
          ? policy.allowCreateTransaction
          : policy.allowUpdateTransaction,
      _ActionPlanEntity.budget => policy.allowUpdateBudget,
      _ActionPlanEntity.category => policy.allowUpdateCategory,
      _ActionPlanEntity.account => policy.allowUpdateAccount,
      // Budget permission never grants recurring-rule or merchant-rule writes.
      _ActionPlanEntity.recurring => false,
      _ActionPlanEntity.merchant => false,
      _ActionPlanEntity.attachment => false,
      _ActionPlanEntity.unknown => false,
    };
  }

  bool _requiresManualConfirmation(AiActionPlanLike plan) {
    final type = '${plan.typeWireName} ${plan.typeName}'.toLowerCase();
    return type.contains('delete') ||
        type.contains('restore') ||
        type.contains('merge') ||
        type.contains('archive') ||
        type.contains('clear') ||
        type.contains('destroy');
  }

  AiRiskLevel _riskForPlan(AiActionPlanLike plan) {
    final type = '${plan.typeWireName} ${plan.typeName}'.toLowerCase();
    if (type.contains('delete') ||
        type.contains('destroy') ||
        type.contains('clear') ||
        type.contains('merge') ||
        type.contains('archive')) {
      return AiRiskLevel.critical;
    }
    if (type.contains('batch') || plan.targetCount > 1) {
      return AiRiskLevel.high;
    }
    if (type.contains('budget') ||
        type.contains('category') ||
        type.contains('account') ||
        type.contains('recurring') ||
        type.contains('merchant')) {
      return AiRiskLevel.high;
    }
    if (type.contains('transaction') || type.contains('attachment')) {
      return AiRiskLevel.medium;
    }
    return AiRiskLevel.high;
  }

  bool _isDestructivePlan(AiActionPlanLike plan) {
    final type = '${plan.typeWireName} ${plan.typeName}'.toLowerCase();
    return type.contains('delete') ||
        type.contains('destroy') ||
        type.contains('clear');
  }

  bool _matchesPlanEntity(String text, AiActionPlanLike plan) {
    final lower = text.toLowerCase();
    final clauses = const TurnIntentClassifier()._writeClauses(lower);
    final scoped = clauses.isEmpty ? lower : clauses.join(' ');
    final entity = _planEntity(plan);
    return switch (entity) {
      _ActionPlanEntity.transaction => _matchesTransaction(scoped),
      _ActionPlanEntity.budget => _containsAny(scoped, const [
          '预算',
          '额度',
          'budget',
        ]),
      _ActionPlanEntity.category =>
        _matchesMasterDataWrite(lower, const ['分类', '种类', 'category']),
      _ActionPlanEntity.account => _matchesMasterDataWrite(lower, const [
          '账户',
          '账号',
          '银行卡',
          '卡号',
          '卡',
          'account',
          'card',
        ]),
      _ActionPlanEntity.recurring => _containsAny(scoped, const [
          '周期',
          '定期',
          '循环',
          '重复',
          '自动扣款',
          '订阅',
          'recurring',
          'repeat',
          'subscription',
        ]),
      _ActionPlanEntity.merchant => _containsAny(scoped, const [
          '商户',
          '商家',
          'merchant',
        ]),
      _ActionPlanEntity.attachment => _containsAny(scoped, const [
          '附件',
          '图片',
          '文件',
          'attachment',
          'file',
          'photo',
        ]),
      _ActionPlanEntity.unknown => false,
    };
  }

  bool _matchesTransaction(String lower) {
    final clauses = const TurnIntentClassifier()._writeClauses(lower);
    final scoped = clauses.isEmpty ? [lower] : clauses;
    for (final clause in scoped) {
      // A clause that writes a budget or category master data is never a
      // transaction plan, even when the same sentence mentions a transaction.
      if (_containsAny(clause, const ['预算', '额度', 'budget'])) continue;
      if (TurnIntentClassifier._masterDataWritePattern.hasMatch(clause)) {
        continue;
      }
      if (_containsAny(clause, const [
        '周期规则',
        '定期规则',
        '自动扣款',
        '订阅',
        'recurring',
        'subscription',
        '附件',
        '图片',
        '文件',
        'attachment',
      ])) {
        continue;
      }
      if (_containsAny(clause, const [
        '交易',
        '流水',
        '支出',
        '收入',
        '账目',
        '记一笔',
        '记下',
        '记录',
        '午餐',
        '晚餐',
        '早餐',
        '餐饮',
        '交通',
        '购物',
        '工资',
        '转账',
        '金额',
        '备注',
        '描述',
        '日期',
        '标题',
        '元',
        '¥',
        '￥',
        'transaction',
        'expense',
        'income',
        'record',
        'amount',
        'note',
        'description',
        'date',
      ])) {
        return true;
      }
    }
    return false;
  }

  bool _matchesMasterDataWrite(String text, List<String> markers) {
    final clauses =
        const TurnIntentClassifier()._writeClauses(text.toLowerCase());
    final scoped = clauses.isEmpty ? [text.toLowerCase()] : clauses;
    return scoped.any(
      (clause) =>
          TurnIntentClassifier._masterDataWritePattern.hasMatch(clause) &&
          _containsAny(clause, markers),
    );
  }

  _ActionPlanEntity _planEntity(AiActionPlanLike plan) {
    final type = '${plan.typeWireName} ${plan.typeName}'.toLowerCase();
    if (type.contains('budget')) return _ActionPlanEntity.budget;
    if (type.contains('category')) return _ActionPlanEntity.category;
    if (type.contains('account')) return _ActionPlanEntity.account;
    if (type.contains('recurring') ||
        type.contains('periodic') ||
        type.contains('subscription')) {
      return _ActionPlanEntity.recurring;
    }
    if (type.contains('merchant')) return _ActionPlanEntity.merchant;
    if (type.contains('attachment')) return _ActionPlanEntity.attachment;
    if (type.contains('transaction')) return _ActionPlanEntity.transaction;
    return _ActionPlanEntity.unknown;
  }

  bool _containsAny(String text, List<String> values) {
    return values.any(text.contains);
  }
}

enum _ActionPlanEntity {
  transaction,
  budget,
  category,
  account,
  recurring,
  merchant,
  attachment,
  unknown,
}

/// Immutable copy of the autonomous limits used by [ActionPolicy].
///
/// It intentionally has no dependency on settings storage so policy tests and
/// the agent loop can construct it directly.
class AiPolicyLimits {
  const AiPolicyLimits({
    this.maxTargets = 20,
    this.maxAmountMinor = 1000000,
    this.maxPlansPerTurn = 3,
    this.requireBiometricAboveMinor = 500000,
    this.allowCreateTransaction = true,
    this.allowUpdateTransaction = true,
    this.allowUpdateBudget = true,
    this.allowUpdateCategory = false,
    this.allowUpdateAccount = false,
  });

  final int maxTargets;
  final int maxAmountMinor;
  final int maxPlansPerTurn;
  final int requireBiometricAboveMinor;
  final bool allowCreateTransaction;
  final bool allowUpdateTransaction;
  final bool allowUpdateBudget;
  final bool allowUpdateCategory;
  final bool allowUpdateAccount;

  /// Intersects the permission snapshot with the latest settings. Every
  /// numeric ceiling keeps the smaller value and every switch requires both
  /// snapshots to allow the entity.
  AiPolicyLimits intersect(AiPolicyLimits other) {
    int minInt(int a, int b) => a < b ? a : b;
    return AiPolicyLimits(
      maxTargets: minInt(maxTargets, other.maxTargets),
      maxAmountMinor: minInt(maxAmountMinor, other.maxAmountMinor),
      maxPlansPerTurn: minInt(maxPlansPerTurn, other.maxPlansPerTurn),
      requireBiometricAboveMinor:
          minInt(requireBiometricAboveMinor, other.requireBiometricAboveMinor),
      allowCreateTransaction:
          allowCreateTransaction && other.allowCreateTransaction,
      allowUpdateTransaction:
          allowUpdateTransaction && other.allowUpdateTransaction,
      allowUpdateBudget: allowUpdateBudget && other.allowUpdateBudget,
      allowUpdateCategory: allowUpdateCategory && other.allowUpdateCategory,
      allowUpdateAccount: allowUpdateAccount && other.allowUpdateAccount,
    );
  }
}
