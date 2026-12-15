import 'dart:convert';

enum ChatMessageRole {
  user,
  assistant,
  tool;

  static ChatMessageRole fromStorage(String value) {
    return switch (value) {
      'assistant' => ChatMessageRole.assistant,
      'tool' => ChatMessageRole.tool,
      _ => ChatMessageRole.user,
    };
  }
}

enum ChatEntrySource {
  manual,
  feed,
  reports,
  insight;

  static ChatEntrySource fromStorage(String? value) {
    return switch (value) {
      'feed' => ChatEntrySource.feed,
      'reports' => ChatEntrySource.reports,
      'insight' => ChatEntrySource.insight,
      _ => ChatEntrySource.manual,
    };
  }
}

/// Context supplied by the page that opened the chat.
///
/// It deliberately contains no book, account, transaction, device or sync
/// identifiers. Only enough information to interpret the user's question is
/// forwarded to the model.
class ChatPageContext {
  const ChatPageContext({
    this.source = ChatEntrySource.manual,
    this.periodStart,
    this.periodEnd,
    this.periodLabel,
    this.insightKind,
    this.insightHeadline,
    this.insightHighlights = const [],
    this.insightAdvice = const [],
  });

  final ChatEntrySource source;
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final String? periodLabel;
  final String? insightKind;
  final String? insightHeadline;
  final List<String> insightHighlights;
  final List<String> insightAdvice;

  bool get hasInsight =>
      (insightHeadline?.trim().isNotEmpty ?? false) ||
      insightHighlights.isNotEmpty ||
      insightAdvice.isNotEmpty;

  Map<String, Object?> toPromptJson() {
    return {
      'entry': source.name,
      if (periodStart != null) 'period_start': _dateOnly(periodStart!),
      if (periodEnd != null) 'period_end': _dateOnly(periodEnd!),
      if (periodLabel != null && periodLabel!.trim().isNotEmpty)
        'period_label': periodLabel!.trim(),
      if (insightKind != null) 'insight_kind': insightKind,
      if (hasInsight)
        'insight': {
          if (insightHeadline != null) 'headline': insightHeadline,
          if (insightHighlights.isNotEmpty)
            'highlights': insightHighlights.take(6).toList(),
          if (insightAdvice.isNotEmpty)
            'advice': insightAdvice.take(6).toList(),
        },
    };
  }

  static ChatPageContext fromQuery(Map<String, String> query) {
    return ChatPageContext(
      source: ChatEntrySource.fromStorage(query['source']),
      periodStart: _tryParseDate(query['from']),
      periodEnd: _tryParseDate(query['to']),
      periodLabel: query['periodLabel'],
      insightKind: query['insightKind'],
      insightHeadline: query['insightHeadline'],
      insightHighlights: _splitQueryList(query['highlights']),
      insightAdvice: _splitQueryList(query['advice']),
    );
  }

  static String _dateOnly(DateTime value) {
    final local = value.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  static DateTime? _tryParseDate(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static List<String> _splitQueryList(String? value) {
    if (value == null || value.trim().isEmpty) return const [];
    return [
      for (final item in value.split('|'))
        if (item.trim().isNotEmpty) item.trim(),
    ];
  }
}

class ChatLaunchRequest {
  const ChatLaunchRequest({
    this.context = const ChatPageContext(),
    this.initialPrompt,
  });

  final ChatPageContext context;
  final String? initialPrompt;
}

class ChatConversation {
  const ChatConversation({
    required this.id,
    required this.bookId,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.archivedAt,
  });

  final String id;
  final String bookId;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? archivedAt;
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.content,
    required this.createdAt,
    this.structuredJson,
    this.model,
    this.promptTokens,
    this.completionTokens,
  });

  final String id;
  final String conversationId;
  final ChatMessageRole role;
  final String content;
  final String? structuredJson;
  final String? model;
  final int? promptTokens;
  final int? completionTokens;
  final DateTime createdAt;

  ChatMessageStructured get structured =>
      ChatMessageStructured.tryParse(structuredJson);
}

class ChatFact {
  const ChatFact({required this.label, required this.value});

  final String label;
  final String value;

  Map<String, Object?> toJson() => {'label': label, 'value': value};

  static ChatFact? tryParse(Object? raw) {
    final map = _asStringMap(raw);
    final label = map?['label']?.toString().trim();
    final value = map?['value']?.toString().trim();
    if (label == null || label.isEmpty || value == null || value.isEmpty) {
      return null;
    }
    return ChatFact(label: label, value: value);
  }
}

class ChatTransactionRef {
  const ChatTransactionRef({
    required this.id,
    required this.occurredAt,
    required this.kind,
    required this.amount,
    this.reference,
    this.candidateTool,
    this.description,
    this.categoryName,
    this.accountName,
  });

  /// Kept locally so the UI can open the transaction. It is never serialized
  /// into a model request.
  final String id;
  final DateTime occurredAt;
  final String kind;
  final String amount;
  final String? reference;
  final String? candidateTool;
  final String? description;
  final String? categoryName;
  final String? accountName;

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'occurred_at': occurredAt.toUtc().toIso8601String(),
      'kind': kind,
      'amount': amount,
      if (reference != null) 'reference': reference,
      if (candidateTool != null) 'candidate_tool': candidateTool,
      if (description != null) 'description': description,
      if (categoryName != null) 'category': categoryName,
      if (accountName != null) 'account': accountName,
    };
  }

  static ChatTransactionRef? tryParse(Object? raw) {
    final map = _asStringMap(raw);
    if (map == null) return null;
    final id = map['id']?.toString();
    final occurredAt = DateTime.tryParse(map['occurred_at']?.toString() ?? '');
    final kind = map['kind']?.toString();
    final amount = map['amount']?.toString();
    if (id == null || id.isEmpty || occurredAt == null || amount == null) {
      return null;
    }
    return ChatTransactionRef(
      id: id,
      occurredAt: occurredAt,
      kind: kind ?? 'expense',
      amount: amount,
      reference: map['reference']?.toString(),
      candidateTool: map['candidate_tool']?.toString(),
      description: map['description']?.toString(),
      categoryName: map['category']?.toString(),
      accountName: map['account']?.toString(),
    );
  }
}

class ChatSource {
  const ChatSource({
    required this.tool,
    required this.title,
    this.conditions = const {},
    this.facts = const [],
    this.transactions = const [],
  });

  final String tool;
  final String title;
  final Map<String, String> conditions;
  final List<ChatFact> facts;
  final List<ChatTransactionRef> transactions;

  Map<String, Object?> toJson() {
    return {
      'tool': tool,
      'title': title,
      if (conditions.isNotEmpty) 'conditions': conditions,
      if (facts.isNotEmpty) 'facts': [for (final fact in facts) fact.toJson()],
      if (transactions.isNotEmpty)
        'transactions': [for (final tx in transactions) tx.toJson()],
    };
  }

  static ChatSource? tryParse(Object? raw) {
    final map = _asStringMap(raw);
    if (map == null) return null;
    final tool = map['tool']?.toString();
    final title = map['title']?.toString();
    if (tool == null || title == null) return null;
    final conditions = <String, String>{};
    final rawConditions = _asStringMap(map['conditions']);
    if (rawConditions != null) {
      for (final entry in rawConditions.entries) {
        final value = entry.value?.toString().trim();
        if (value != null && value.isNotEmpty) {
          conditions[entry.key] = value;
        }
      }
    }
    return ChatSource(
      tool: tool,
      title: title,
      conditions: conditions,
      facts: [
        if (map['facts'] is List)
          for (final fact in map['facts'] as List)
            if (ChatFact.tryParse(fact) case final parsed?) parsed,
      ],
      transactions: [
        if (map['transactions'] is List)
          for (final tx in map['transactions'] as List)
            if (ChatTransactionRef.tryParse(tx) case final parsed?) parsed,
      ],
    );
  }
}

enum AiDraftKind {
  expense,
  income;

  static AiDraftKind fromStorage(String? value) =>
      value == 'income' ? AiDraftKind.income : AiDraftKind.expense;
}

/// A transaction draft that has not touched the ledger. The user must confirm
/// it through the normal Quick Entry flow.
class AiTransactionDraft {
  const AiTransactionDraft({
    required this.kind,
    required this.occurredAt,
    required this.amountMinor,
    required this.description,
    this.categoryId,
    this.categoryName,
    this.accountId,
    this.accountName,
    this.warnings = const [],
  });

  final AiDraftKind kind;
  final DateTime occurredAt;
  final BigInt amountMinor;
  final String description;
  final String? categoryId;
  final String? categoryName;
  final String? accountId;
  final String? accountName;
  final List<String> warnings;

  bool get canPrefillCategory => categoryId != null;
  bool get canPrefillAccount => accountId != null;

  /// Public representation sent back to the model. Internal matching ids are
  /// intentionally omitted.
  Map<String, Object?> toPublicJson() {
    return {
      'status': 'draft_ready',
      'requires_confirmation': true,
      'kind': kind.name,
      'occurred_at': _dateOnly(occurredAt),
      'amount_yuan': formatChatAmount(amountMinor),
      'description': description,
      if (categoryName != null) 'category': categoryName,
      if (accountName != null) 'account': accountName,
      'category_matched': canPrefillCategory,
      'account_matched': canPrefillAccount,
      if (warnings.isNotEmpty) 'warnings': warnings,
    };
  }

  Map<String, Object?> toJson() {
    return {
      'kind': kind.name,
      'occurred_at': occurredAt.toUtc().toIso8601String(),
      'amount_minor': amountMinor.toString(),
      'description': description,
      if (categoryId != null) 'category_id': categoryId,
      if (categoryName != null) 'category_name': categoryName,
      if (accountId != null) 'account_id': accountId,
      if (accountName != null) 'account_name': accountName,
      if (warnings.isNotEmpty) 'warnings': warnings,
    };
  }

  static AiTransactionDraft? tryParse(Object? raw) {
    final map = _asStringMap(raw);
    if (map == null) return null;
    final amount = BigInt.tryParse(map['amount_minor']?.toString() ?? '');
    final occurredAt = DateTime.tryParse(map['occurred_at']?.toString() ?? '');
    final description = map['description']?.toString();
    if (amount == null || occurredAt == null || description == null) {
      return null;
    }
    return AiTransactionDraft(
      kind: AiDraftKind.fromStorage(map['kind']?.toString()),
      occurredAt: occurredAt.toLocal(),
      amountMinor: amount,
      description: description,
      categoryId: map['category_id']?.toString(),
      categoryName: map['category_name']?.toString(),
      accountId: map['account_id']?.toString(),
      accountName: map['account_name']?.toString(),
      warnings: [
        if (map['warnings'] is List)
          for (final warning in map['warnings'] as List)
            if (warning.toString().trim().isNotEmpty) warning.toString().trim(),
      ],
    );
  }
}

class ChatAction {
  const ChatAction({required this.type, this.filters = const {}});

  final String type;
  final Map<String, String> filters;

  Map<String, Object?> toJson() {
    return {'type': type, if (filters.isNotEmpty) 'filters': filters};
  }

  static ChatAction? tryParse(Object? raw) {
    final map = _asStringMap(raw);
    if (map == null) return null;
    final type = map['type']?.toString();
    if (type == null || type.isEmpty) return null;
    final filters = <String, String>{};
    final rawFilters = _asStringMap(map['filters']);
    if (rawFilters != null) {
      for (final entry in rawFilters.entries) {
        final value = entry.value?.toString().trim();
        if (value != null && value.isNotEmpty) {
          filters[entry.key] = value;
        }
      }
    }
    return ChatAction(type: type, filters: filters);
  }
}

class ChatMessageStructured {
  const ChatMessageStructured({
    this.sources = const [],
    this.draft,
    this.action,
    this.actionPlanId,
    this.actionPlanIds = const [],
    this.ambiguousCandidates = const [],
    this.toolNames = const [],
    this.autoExecuted = const [],
  });

  final List<ChatSource> sources;
  final AiTransactionDraft? draft;
  final ChatAction? action;
  final String? actionPlanId;
  final List<String> actionPlanIds;
  final List<ChatTransactionRef> ambiguousCandidates;
  final List<String> toolNames;
  final List<String> autoExecuted;

  Map<String, Object?> toJson() {
    return {
      if (sources.isNotEmpty)
        'sources': [for (final source in sources) source.toJson()],
      if (draft != null) 'draft': draft!.toJson(),
      if (action != null) 'action': action!.toJson(),
      if (actionPlanId != null) 'action_plan_id': actionPlanId,
      if (actionPlanIds.isNotEmpty) 'action_plan_ids': actionPlanIds,
      if (ambiguousCandidates.isNotEmpty)
        'ambiguous_candidates': [
          for (final candidate in ambiguousCandidates) candidate.toJson(),
        ],
      if (toolNames.isNotEmpty) 'tools': toolNames,
      if (autoExecuted.isNotEmpty) 'auto_executed': autoExecuted,
    };
  }

  static ChatMessageStructured tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const ChatMessageStructured();
    }
    try {
      final decoded = jsonDecode(raw);
      return fromJson(decoded);
    } catch (_) {
      return const ChatMessageStructured();
    }
  }

  static ChatMessageStructured fromJson(Object? raw) {
    final map = _asStringMap(raw);
    if (map == null) return const ChatMessageStructured();
    final actionPlanId = map['action_plan_id']?.toString();
    final actionPlanIds = <String>[
      if (map['action_plan_ids'] is List)
        for (final id in map['action_plan_ids'] as List)
          if (id.toString().trim().isNotEmpty) id.toString().trim(),
      if (actionPlanId != null &&
          actionPlanId.trim().isNotEmpty &&
          !(map['action_plan_ids'] is List &&
              (map['action_plan_ids'] as List)
                  .map((id) => id.toString())
                  .contains(actionPlanId)))
        actionPlanId.trim(),
    ];
    return ChatMessageStructured(
      sources: [
        if (map['sources'] is List)
          for (final source in map['sources'] as List)
            if (ChatSource.tryParse(source) case final parsed?) parsed,
      ],
      draft: AiTransactionDraft.tryParse(map['draft']),
      action: ChatAction.tryParse(map['action']),
      actionPlanId: actionPlanId,
      actionPlanIds: actionPlanIds,
      ambiguousCandidates: [
        if (map['ambiguous_candidates'] is List)
          for (final candidate in map['ambiguous_candidates'] as List)
            if (ChatTransactionRef.tryParse(candidate) case final parsed?)
              parsed,
      ],
      toolNames: [
        if (map['tools'] is List)
          for (final tool in map['tools'] as List)
            if (tool.toString().trim().isNotEmpty) tool.toString().trim(),
      ],
      autoExecuted: [
        if (map['auto_executed'] is List)
          for (final item in map['auto_executed'] as List)
            if (item.toString().trim().isNotEmpty) item.toString().trim(),
      ],
    );
  }
}

class ChatTurnResult {
  const ChatTurnResult({
    required this.conversation,
    required this.userMessage,
    required this.assistantMessage,
  });

  final ChatConversation conversation;
  final ChatMessage userMessage;
  final ChatMessage assistantMessage;

  ChatMessageStructured get structured => assistantMessage.structured;
}

class ChatToolObservation {
  const ChatToolObservation({
    required this.tool,
    required this.arguments,
    required this.result,
  });

  final String tool;
  final Map<String, dynamic> arguments;
  final Map<String, Object?> result;

  /// Public, projection-only representation reused by all model protocols.
  ///
  /// The result is always passed through [ChatModelProjection.publicData],
  /// which removes internal identifiers, private protocol fields, paths and
  /// credentials recursively.
  Map<String, Object?> toModelJson({
    int maxStringLength = ChatModelProjection.defaultMaxStringLength,
    int maxItems = ChatModelProjection.defaultMaxItems,
  }) {
    return ChatModelProjection.observation(
      this,
      maxStringLength: maxStringLength,
      maxItems: maxItems,
    );
  }

  /// Deterministic local summary used when an older result is compressed.
  Map<String, Object?> toModelSummaryJson() {
    return ChatModelProjection.observationSummary(this);
  }
}

/// Single public allow-list projection for every model-bound payload.
class ChatModelProjection {
  const ChatModelProjection._();

  static const int defaultMaxStringLength = 800;
  static const int defaultMaxItems = 60;
  static const int maxDepth = 12;

  static const Set<String> _allowedKeys = {
    // Tool result / source / common public fields.
    'account', 'account_name', 'accounts', 'action_type', 'active',
    'active_count', 'advice', 'after', 'all_time', 'ambiguous_candidates',
    'amount', 'amount_minor', 'amount_yuan', 'arguments', 'asset_total',
    'attachment_count', 'attachments', 'auto_executed', 'balance', 'before',
    'budget_count', 'budgets', 'built_in_rule_count', 'by_month',
    'candidate_count', 'candidates', 'categories', 'category',
    'category_filter', 'category_matched', 'category_name', 'changes',
    'code', 'confidence', 'confirmation_owner', 'context_truncated', 'count',
    'created_at', 'currency', 'current', 'custom_rule_count', 'date',
    'day_of_month', 'delta', 'description', 'do_not_reconfirm', 'draft',
    'entries', 'entity', 'entry', 'error', 'error_code', 'execution_mode',
    'expense', 'expense_by_category', 'expense_category_changes',
    'expense_count', 'expires_at', 'facts', 'field', 'file_name', 'filters',
    'from', 'has_action_plan', 'headline', 'highlights', 'hit_count',
    'income', 'income_by_category', 'income_count', 'insight', 'insight_kind',
    'items', 'keyword', 'kind', 'label', 'level', 'liability_total',
    'listed_count', 'local_time', 'marker', 'matched_count', 'max', 'memory',
    'message', 'mime', 'min', 'month', 'mutation', 'name', 'needles',
    'next_run_date', 'next_step', 'note', 'occurred_at', 'over_budget',
    'over_budget_count', 'page', 'parent', 'parent_name', 'patch', 'period',
    'period_end', 'period_label', 'period_start', 'previous', 'question',
    'reasoning_level', 'recent_conversation', 'records', 'reference',
    'remaining', 'remaining_tool_rounds', 'requires_confirmation', 'result',
    'risk', 'role', 'rows', 'rule_count', 'rules', 'scope', 'selector',
    'shortened', 'splits', 'spent', 'statement', 'status', 'summary',
    'summary_truncated', 'target_count', 'target_name', 'text', 'time',
    'title', 'to', 'today', 'tool', 'tool_results', 'tools', 'total',
    'do_not_auto_execute', 'do_not_confirm', 'requires_requery',
    'total_limit', 'total_spent', 'totals', 'transactions', 'truncated',
    'type', 'undoable', 'upload_status', 'user_reply_intent', 'value',
    'verified_totals', 'warnings',
    // Tool argument keys (camelCase variants used by the tool catalog).
    'accountName', 'allExpenses', 'allTime', 'amountYuan', 'budgetName',
    'candidateReference', 'categoryName', 'comparePrevious', 'dayOfMonth',
    'deltaYuan', 'displayText', 'display_text', 'fileName', 'fromAccountName',
    'fundingAccountName', 'increaseByYuan', 'key', 'limit', 'makeRoot',
    'maxAmountYuan', 'minAmountYuan', 'needle', 'occurredAt',
    'parentCategoryName', 'rawPatch', 'recurringRuleName', 'ruleName',
    'targetAccountName', 'targetCategoryName', 'toAccountName',
    'toCategoryName',
  };

  static const Set<String> _dynamicKeyContainers = {
    'expense_by_category',
    'income_by_category',
    'expense_category_changes',
    'by_month',
    'totals',
    'verified_totals',
    'filters',
    'conditions',
  };

  static const List<String> _deniedFragments = [
    'token',
    'secret',
    'password',
    'passwd',
    'authorization',
    'apikey',
    'api_key',
    'credential',
    'cookie',
    'path',
    'uri',
    'url',
    'prompt',
    'system',
    'internal',
    'private',
    'raw',
    'wire',
    'protocol',
    'provider',
    'debug',
    'stack',
    'trace',
    'sql',
    'sync',
    'device',
    'book',
    'conversation',
    'database',
    'db_',
    'uuid',
  ];

  static final RegExp _apiKeyPattern = RegExp(
    r'''\b(?:sk-[A-Za-z0-9_-]{8,}|(?:ghp|gho|github_pat|xox[baprs])-[A-Za-z0-9_-]{8,})\b''',
    caseSensitive: false,
  );
  static final RegExp _bearerPattern = RegExp(
    r'''\bBearer\s+[A-Za-z0-9._~+/=-]{6,}''',
    caseSensitive: false,
  );
  static final RegExp _secretAssignmentPattern = RegExp(
    r'''\b(api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|authorization)\b\s*[:=]\s*("[^"]*"|'[^']*'|[^\s,，;；]+)''',
    caseSensitive: false,
  );
  static final RegExp _longNumberPattern = RegExp(
    r'''\b\d{15,19}\b''',
  );
  static final RegExp _privateKeyPattern = RegExp(
    r'''-----BEGIN[^-]+PRIVATE KEY-----[\s\S]*?-----END[^-]+PRIVATE KEY-----''',
  );
  static final RegExp _unixPathPattern = RegExp(
    r'''/(?:Users|home|private|var|tmp|etc|opt|mnt|srv|root|Volumes|Applications|Library|System|data)(?:/[^\s"'<>|,，;；]+)*''',
  );
  static final RegExp _windowsPathPattern = RegExp(
    r'''\b[A-Za-z]:\\[^\s"'<>|,，;；]+''',
  );
  static final RegExp _fileUriPattern = RegExp(
    r'''\b(?:file|content)://[^\s"'<>|,，;；]+''',
    caseSensitive: false,
  );
  static final RegExp _homePathPattern = RegExp(
    r'''~/[^\s"'<>|,，;；]+''',
  );

  static String redactText(
    String value, {
    int maxLength = defaultMaxStringLength,
  }) {
    var text = value;
    text = text.replaceAll(_privateKeyPattern, '[已脱敏]');
    text = text.replaceAll(_apiKeyPattern, '[已脱敏]');
    text = text.replaceAll(_bearerPattern, '[已脱敏]');
    text = text.replaceAllMapped(
      _secretAssignmentPattern,
      (match) => '${match.group(1)}=[已脱敏]',
    );
    text = text.replaceAll(_longNumberPattern, '[已脱敏]');
    text = text.replaceAll(_fileUriPattern, '[已脱敏路径]');
    text = text.replaceAll(_windowsPathPattern, '[已脱敏路径]');
    text = text.replaceAll(_unixPathPattern, '[已脱敏路径]');
    text = text.replaceAll(_homePathPattern, '[已脱敏路径]');
    return truncate(text, maxLength);
  }

  static String truncate(String value, int maxLength) {
    if (maxLength <= 0 || value.length <= maxLength) return value;
    if (maxLength <= 1) return '…';
    final headLength = (maxLength * 0.65).floor().clamp(1, maxLength - 1);
    final tailLength =
        (maxLength * 0.25).floor().clamp(0, maxLength - 1 - headLength);
    final tail =
        tailLength <= 0 ? '' : value.substring(value.length - tailLength);
    return '${value.substring(0, headLength)}…$tail';
  }

  static bool _looksLikeIdKey(String key) {
    final lower = key.trim().toLowerCase();
    if (lower == 'id' || lower == 'ids') return true;
    if (lower.endsWith('_id') || lower.endsWith('_ids')) return true;
    if (RegExp(r'[a-z0-9]Ids?$').hasMatch(key.trim())) return true;
    final compact = lower.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return compact == 'id' || compact == 'ids' || compact.endsWith('ids');
  }

  static bool _isSafeKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty || trimmed.startsWith('_')) return false;
    if (_looksLikeIdKey(trimmed)) return false;
    final lower = trimmed.toLowerCase();
    for (final fragment in _deniedFragments) {
      if (lower.contains(fragment)) return false;
    }
    return _allowedKeys.contains(trimmed);
  }

  static bool _isSafeDynamicKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty || trimmed.length > 120) return false;
    if (trimmed.startsWith('_')) return false;
    if (_looksLikeIdKey(trimmed)) return false;
    final lower = trimmed.toLowerCase();
    for (final fragment in _deniedFragments) {
      if (lower.contains(fragment)) return false;
    }
    return true;
  }

  static Object? publicData(
    Object? raw, {
    int maxStringLength = defaultMaxStringLength,
    int maxItems = defaultMaxItems,
    int depth = 0,
    bool allowDynamicKeys = false,
  }) {
    if (raw == null || raw is bool || raw is num) return raw;
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.length >= 2 &&
          ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
              (trimmed.startsWith('[') && trimmed.endsWith(']')))) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map || decoded is List) {
            return publicData(
              decoded,
              maxStringLength: maxStringLength,
              maxItems: maxItems,
              depth: depth + 1,
              allowDynamicKeys: allowDynamicKeys,
            );
          }
        } catch (_) {
          // Fall through to text redaction for non-JSON strings.
        }
      }
      return redactText(raw, maxLength: maxStringLength);
    }
    if (depth > maxDepth) return '[深度截断]';
    if (raw is Map) {
      final projected = <String, Object?>{};
      for (final entry in raw.entries) {
        final rawKey = entry.key.toString();
        final safeKey = allowDynamicKeys
            ? (_isSafeDynamicKey(rawKey)
                ? redactText(rawKey.trim(), maxLength: 120)
                : null)
            : (_isSafeKey(rawKey) ? rawKey : null);
        if (safeKey == null) continue;
        final childDynamic =
            allowDynamicKeys || _dynamicKeyContainers.contains(rawKey);
        final value = publicData(
          entry.value,
          maxStringLength: maxStringLength,
          maxItems: maxItems,
          depth: depth + 1,
          allowDynamicKeys: childDynamic,
        );
        if (value == null) continue;
        projected[safeKey] = value;
      }
      return projected;
    }
    if (raw is Iterable) {
      final list = raw.toList(growable: false);
      final limit = maxItems <= 0 ? 0 : maxItems;
      return [
        for (final item in list.take(limit))
          publicData(
            item,
            maxStringLength: maxStringLength,
            maxItems: maxItems,
            depth: depth + 1,
            allowDynamicKeys: allowDynamicKeys,
          ),
      ];
    }
    return redactText(raw.toString(), maxLength: maxStringLength);
  }

  static Map<String, Object?> _asMap(Object? raw) {
    if (raw is Map<String, Object?>) return raw;
    if (raw is Map) {
      return {
        for (final entry in raw.entries) entry.key.toString(): entry.value,
      };
    }
    return <String, Object?>{};
  }

  static Map<String, Object?> observation(
    ChatToolObservation observation, {
    int maxStringLength = defaultMaxStringLength,
    int maxItems = defaultMaxItems,
  }) {
    return {
      'tool': redactText(observation.tool, maxLength: 80),
      'arguments': _asMap(
        publicData(
          observation.arguments,
          maxStringLength: maxStringLength,
          maxItems: maxItems,
        ),
      ),
      'result': _asMap(
        publicData(
          observation.result,
          maxStringLength: maxStringLength,
          maxItems: maxItems,
        ),
      ),
    };
  }

  static Map<String, Object?> observationSummary(
    ChatToolObservation observation,
  ) {
    return summarizeTool(
      tool: observation.tool,
      arguments: observation.arguments,
      result: observation.result,
    );
  }

  static Map<String, Object?> summarizeTool({
    required String tool,
    Object? arguments,
    Object? result,
  }) {
    final projectedArguments = _asMap(
      publicData(arguments, maxStringLength: 160, maxItems: 10),
    );
    final projectedResult = _asMap(
      publicData(result, maxStringLength: 240, maxItems: 0),
    );
    final summaryResult = <String, Object?>{};
    for (final entry in projectedResult.entries) {
      final value = entry.value;
      if (value is List) continue;
      if (value is Map) {
        if (entry.key == 'period' ||
            entry.key == 'totals' ||
            entry.key == 'filters' ||
            entry.key == 'expense_by_category' ||
            entry.key == 'income_by_category' ||
            entry.key == 'by_month' ||
            entry.key == 'expense_category_changes') {
          summaryResult[entry.key] = value;
        }
        continue;
      }
      if (value != null) summaryResult[entry.key] = value;
    }
    final hitCount = _inferHitCount(result);
    if (hitCount != null) summaryResult['hit_count'] = hitCount;
    final totals = <String, Object?>{};
    void collectTotals(Map map) {
      for (final entry in map.entries) {
        final key = entry.key.toString();
        final lower = key.toLowerCase();
        if (lower == 'count' || lower.endsWith('_count')) continue;
        if (lower.contains('total') ||
            lower.contains('amount') ||
            lower.contains('balance') ||
            lower.contains('income') ||
            lower.contains('expense') ||
            lower.contains('limit') ||
            lower.contains('spent') ||
            lower.contains('remaining') ||
            lower.contains('sum')) {
          final value = entry.value;
          if (value is String || value is num) totals[key] = value;
        }
      }
    }

    collectTotals(summaryResult);
    final nestedTotals = summaryResult['totals'];
    if (nestedTotals is Map) collectTotals(nestedTotals);
    if (totals.isNotEmpty) summaryResult['verified_totals'] = totals;
    summaryResult['truncated'] = true;
    summaryResult['summary'] = true;
    return {
      'tool': redactText(tool, maxLength: 80),
      'arguments': projectedArguments,
      'result': summaryResult,
    };
  }

  static int? _inferHitCount(Object? rawResult) {
    if (rawResult is! Map) return null;
    for (final key in const [
      'matched_count',
      'listed_count',
      'candidate_count',
      'count',
      'rule_count',
      'budget_count',
      'attachment_count',
      'active_count',
      'expense_count',
      'income_count',
    ]) {
      final value = rawResult[key];
      if (value is num) return value.toInt();
      if (value is String) {
        final parsed = int.tryParse(value);
        if (parsed != null) return parsed;
      }
    }
    for (final value in rawResult.values) {
      if (value is List) return value.length;
    }
    return null;
  }
}

class ChatException implements Exception {
  const ChatException(this.message, {this.conversationId});

  final String message;
  final String? conversationId;

  @override
  String toString() => message;
}

String formatChatAmount(BigInt minor) {
  final negative = minor.isNegative;
  final absolute = minor.abs();
  final yuan = absolute ~/ BigInt.from(100);
  final cents = (absolute % BigInt.from(100)).toString().padLeft(2, '0');
  return '${negative ? '-' : ''}$yuan.$cents';
}

String _dateOnly(DateTime value) {
  final local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

Map<String, dynamic>? _asStringMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return {for (final entry in raw.entries) entry.key.toString(): entry.value};
  }
  return null;
}
