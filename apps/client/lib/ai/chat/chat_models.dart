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

  Map<String, Object?> toModelJson() {
    return {'tool': tool, 'arguments': arguments, 'result': result};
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
