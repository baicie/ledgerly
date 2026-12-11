import '../../data/ledger_repository.dart';
import 'chat_models.dart';

enum AiActionType {
  updateTransaction,
  deleteTransaction,
  batchUpdateTransaction;

  String get wireName => switch (this) {
        updateTransaction => 'update_transaction',
        deleteTransaction => 'delete_transaction',
        batchUpdateTransaction => 'batch_update_transaction',
      };

  static AiActionType fromStorage(String? value) {
    return switch (value) {
      'delete_transaction' || 'deleteTransaction' => deleteTransaction,
      'batch_update_transaction' ||
      'batchUpdateTransaction' =>
        batchUpdateTransaction,
      _ => updateTransaction,
    };
  }
}

enum AiActionPlanStatus {
  prepared,
  awaitingConfirmation,
  executing,
  applied,
  cancelled,
  stale,
  failed,
  expired;

  static AiActionPlanStatus fromStorage(String? value) {
    for (final status in values) {
      if (status.name == value) return status;
    }
    return prepared;
  }
}

enum AiTransactionField {
  occurredAt,
  amount,
  description,
  category,
  account,
  toAccount,
}

class AiTransactionChange {
  const AiTransactionChange({
    required this.field,
    required this.before,
    required this.after,
  });

  final AiTransactionField field;
  final String before;
  final String after;

  Map<String, Object?> toJson() {
    return {
      'field': field.name,
      'before': before,
      'after': after,
    };
  }
}

class PatchValue<T> {
  const PatchValue.absent()
      : isPresent = false,
        value = null;

  const PatchValue.present(this.value) : isPresent = true;

  final bool isPresent;
  final T? value;

  Map<String, Object?> toJson(Object? Function(T? value) encode) {
    return {'present': isPresent, 'value': encode(value)};
  }
}

class AiTransactionSnapshot {
  const AiTransactionSnapshot({
    required this.occurredAt,
    required this.amountMinor,
    required this.description,
    required this.kind,
    this.categoryAccountId,
    this.categoryName,
    this.accountId,
    this.accountName,
    this.toAccountId,
    this.toAccountName,
  });

  factory AiTransactionSnapshot.fromEditable(EditableTransaction transaction) {
    return AiTransactionSnapshot(
      occurredAt: transaction.occurredAt,
      amountMinor: transaction.amountMinor,
      description: transaction.description,
      kind: transaction.kind,
      categoryAccountId: transaction.categoryAccountId,
      categoryName: transaction.categoryName,
      accountId: transaction.accountId,
      accountName: transaction.accountName,
      toAccountId: transaction.toAccountId,
      toAccountName: transaction.toAccountName,
    );
  }

  final DateTime occurredAt;
  final BigInt amountMinor;
  final String? description;
  final TransactionSummaryKind kind;
  final String? categoryAccountId;
  final String? categoryName;
  final String? accountId;
  final String? accountName;
  final String? toAccountId;
  final String? toAccountName;

  bool matches(EditableTransaction current) {
    return current.occurredAt.toUtc() == occurredAt.toUtc() &&
        current.amountMinor == amountMinor &&
        current.description == description &&
        current.kind == kind &&
        current.categoryAccountId == categoryAccountId &&
        current.accountId == accountId &&
        current.toAccountId == toAccountId;
  }

  Map<String, Object?> toJson() {
    return {
      'occurred_at': occurredAt.toUtc().toIso8601String(),
      'amount_minor': amountMinor.toString(),
      'description': description,
      'kind': kind.name,
      'category_account_id': categoryAccountId,
      'category_name': categoryName,
      'account_id': accountId,
      'account_name': accountName,
      'to_account_id': toAccountId,
      'to_account_name': toAccountName,
    };
  }

  static AiTransactionSnapshot? tryParse(Object? raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    final occurredAt = DateTime.tryParse(map['occurred_at']?.toString() ?? '');
    final amount = BigInt.tryParse(map['amount_minor']?.toString() ?? '');
    if (occurredAt == null || amount == null) return null;
    final kind = TransactionSummaryKind.values.firstWhere(
      (value) => value.name == map['kind'],
      orElse: () => TransactionSummaryKind.expense,
    );
    return AiTransactionSnapshot(
      occurredAt: occurredAt,
      amountMinor: amount,
      description: map['description']?.toString(),
      kind: kind,
      categoryAccountId: map['category_account_id']?.toString(),
      categoryName: map['category_name']?.toString(),
      accountId: map['account_id']?.toString(),
      accountName: map['account_name']?.toString(),
      toAccountId: map['to_account_id']?.toString(),
      toAccountName: map['to_account_name']?.toString(),
    );
  }
}

class AiTransactionPatch {
  const AiTransactionPatch({
    this.occurredAt = const PatchValue.absent(),
    this.amountMinor = const PatchValue.absent(),
    this.description = const PatchValue.absent(),
    this.categoryAccountId = const PatchValue.absent(),
    this.categoryName = const PatchValue.absent(),
    this.accountId = const PatchValue.absent(),
    this.accountName = const PatchValue.absent(),
    this.toAccountId = const PatchValue.absent(),
    this.toAccountName = const PatchValue.absent(),
  });

  final PatchValue<DateTime> occurredAt;
  final PatchValue<BigInt> amountMinor;
  final PatchValue<String?> description;
  final PatchValue<String> categoryAccountId;
  final PatchValue<String> categoryName;
  final PatchValue<String> accountId;
  final PatchValue<String> accountName;
  final PatchValue<String> toAccountId;
  final PatchValue<String> toAccountName;

  bool get isEmpty =>
      !occurredAt.isPresent &&
      !amountMinor.isPresent &&
      !description.isPresent &&
      !categoryAccountId.isPresent &&
      !accountId.isPresent &&
      !toAccountId.isPresent;

  bool get isStructurallyValid =>
      (!occurredAt.isPresent || occurredAt.value != null) &&
      (!amountMinor.isPresent || amountMinor.value != null) &&
      (!categoryAccountId.isPresent || categoryAccountId.value != null) &&
      (!accountId.isPresent || accountId.value != null) &&
      (!toAccountId.isPresent || toAccountId.value != null);

  EditableTransaction apply(EditableTransaction current) {
    return EditableTransaction(
      id: current.id,
      bookId: current.bookId,
      version: current.version,
      occurredAt: occurredAt.isPresent ? occurredAt.value! : current.occurredAt,
      kind: current.kind,
      amountMinor:
          amountMinor.isPresent ? amountMinor.value! : current.amountMinor,
      entryCount: current.entryCount,
      isAiEditable: current.isAiEditable,
      description:
          description.isPresent ? description.value : current.description,
      categoryAccountId: categoryAccountId.isPresent
          ? categoryAccountId.value
          : current.categoryAccountId,
      categoryName:
          categoryName.isPresent ? categoryName.value : current.categoryName,
      accountId: accountId.isPresent ? accountId.value : current.accountId,
      accountName:
          accountName.isPresent ? accountName.value : current.accountName,
      toAccountId:
          toAccountId.isPresent ? toAccountId.value : current.toAccountId,
      toAccountName:
          toAccountName.isPresent ? toAccountName.value : current.toAccountName,
      source: current.source,
      sourceEventFingerprint: current.sourceEventFingerprint,
      deletedAt: current.deletedAt,
    );
  }

  List<AiTransactionChange> changes(AiTransactionSnapshot before) {
    return [
      if (occurredAt.isPresent)
        AiTransactionChange(
          field: AiTransactionField.occurredAt,
          before: _dateOnly(before.occurredAt),
          after: _dateOnly(occurredAt.value!),
        ),
      if (amountMinor.isPresent)
        AiTransactionChange(
          field: AiTransactionField.amount,
          before: formatChatAmount(before.amountMinor),
          after: formatChatAmount(amountMinor.value!),
        ),
      if (description.isPresent)
        AiTransactionChange(
          field: AiTransactionField.description,
          before: _displayText(before.description),
          after: _displayText(description.value),
        ),
      if (categoryAccountId.isPresent)
        AiTransactionChange(
          field: AiTransactionField.category,
          before: _displayText(before.categoryName),
          after: _displayText(categoryName.value),
        ),
      if (accountId.isPresent)
        AiTransactionChange(
          field: AiTransactionField.account,
          before: _displayText(before.accountName),
          after: _displayText(accountName.value),
        ),
      if (toAccountId.isPresent)
        AiTransactionChange(
          field: AiTransactionField.toAccount,
          before: _displayText(before.toAccountName),
          after: _displayText(toAccountName.value),
        ),
    ];
  }

  Map<String, Object?> toJson() {
    return {
      'occurred_at': occurredAt.toJson(
        (value) => value?.toUtc().toIso8601String(),
      ),
      'amount_minor': amountMinor.toJson((value) => value?.toString()),
      'description': description.toJson((value) => value),
      'category_account_id': categoryAccountId.toJson((value) => value),
      'category_name': categoryName.toJson((value) => value),
      'account_id': accountId.toJson((value) => value),
      'account_name': accountName.toJson((value) => value),
      'to_account_id': toAccountId.toJson((value) => value),
      'to_account_name': toAccountName.toJson((value) => value),
    };
  }

  static AiTransactionPatch? tryParse(Object? raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    return AiTransactionPatch(
      occurredAt: _patch<DateTime>(
        map['occurred_at'],
        (value) => DateTime.tryParse(value?.toString() ?? ''),
      ),
      amountMinor: _patch<BigInt>(
        map['amount_minor'],
        (value) => BigInt.tryParse(value?.toString() ?? ''),
      ),
      description: _patch<String?>(
        map['description'],
        (value) => value?.toString(),
      ),
      categoryAccountId: _patch<String>(
        map['category_account_id'],
        (value) => value?.toString(),
      ),
      categoryName: _patch<String>(
        map['category_name'],
        (value) => value?.toString(),
      ),
      accountId: _patch<String>(
        map['account_id'],
        (value) => value?.toString(),
      ),
      accountName: _patch<String>(
        map['account_name'],
        (value) => value?.toString(),
      ),
      toAccountId: _patch<String>(
        map['to_account_id'],
        (value) => value?.toString(),
      ),
      toAccountName: _patch<String>(
        map['to_account_name'],
        (value) => value?.toString(),
      ),
    );
  }
}

class AiTransactionOperation {
  const AiTransactionOperation({
    required this.transactionId,
    required this.baseVersion,
    required this.before,
    required this.patch,
  });

  final String transactionId;
  final int baseVersion;
  final AiTransactionSnapshot before;
  final AiTransactionPatch patch;

  List<AiTransactionChange> get changes => patch.changes(before);

  Map<String, Object?> toJson() {
    return {
      'transaction_id': transactionId,
      'base_version': baseVersion,
      'before': before.toJson(),
      'patch': patch.toJson(),
    };
  }

  static AiTransactionOperation? tryParse(Object? raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    final transactionId = map['transaction_id']?.toString();
    final baseVersion = int.tryParse(map['base_version']?.toString() ?? '');
    final before = AiTransactionSnapshot.tryParse(map['before']);
    final patch = AiTransactionPatch.tryParse(map['patch']);
    if (transactionId == null ||
        transactionId.isEmpty ||
        baseVersion == null ||
        before == null ||
        patch == null) {
      return null;
    }
    return AiTransactionOperation(
      transactionId: transactionId,
      baseVersion: baseVersion,
      before: before,
      patch: patch,
    );
  }
}

class AiActionPlan {
  const AiActionPlan({
    required this.id,
    required this.bookId,
    required this.conversationId,
    required this.type,
    required this.summary,
    required this.operations,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    this.revision = 0,
    this.errorMessage,
    this.executionId,
    this.executionStartedAt,
    this.appliedAt,
  });

  final String id;
  final String bookId;
  final String conversationId;
  final AiActionType type;
  final String summary;
  final List<AiTransactionOperation> operations;
  final AiActionPlanStatus status;
  final int revision;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? errorMessage;
  final String? executionId;
  final DateTime? executionStartedAt;
  final DateTime? appliedAt;

  int get targetCount => operations.length;

  bool get canConfirm =>
      status == AiActionPlanStatus.awaitingConfirmation &&
      expiresAt.isAfter(DateTime.now().toUtc());

  AiActionPlan copyWith({
    String? summary,
    AiActionPlanStatus? status,
    int? revision,
    String? errorMessage,
    bool clearErrorMessage = false,
    String? executionId,
    DateTime? executionStartedAt,
    DateTime? appliedAt,
  }) {
    return AiActionPlan(
      id: id,
      bookId: bookId,
      conversationId: conversationId,
      type: type,
      summary: summary ?? this.summary,
      operations: operations,
      status: status ?? this.status,
      revision: revision ?? this.revision,
      createdAt: createdAt,
      expiresAt: expiresAt,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      executionId: executionId ?? this.executionId,
      executionStartedAt: executionStartedAt ?? this.executionStartedAt,
      appliedAt: appliedAt ?? this.appliedAt,
    );
  }

  Map<String, Object?> toModelJson() {
    return {
      'status': 'action_plan_ready',
      'requires_confirmation': true,
      'action_plan_id': id,
      'action_type': type.wireName,
      'summary': _truncateText(summary, 160),
      'target_count': targetCount,
      'expires_at': expiresAt.toUtc().toIso8601String(),
      'changes': [
        for (final operation in operations)
          for (final change in operation.changes)
            {
              'field': change.field.name,
              'before': _truncateText(change.before, 80),
              'after': _truncateText(change.after, 80),
            },
      ],
    };
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'book_id': bookId,
      'conversation_id': conversationId,
      'action_type': type.wireName,
      'summary': summary,
      'operations': [for (final operation in operations) operation.toJson()],
      'status': status.name,
      'revision': revision,
      'created_at': createdAt.toUtc().toIso8601String(),
      'expires_at': expiresAt.toUtc().toIso8601String(),
      'error_message': errorMessage,
      'execution_id': executionId,
      'execution_started_at': executionStartedAt?.toUtc().toIso8601String(),
      'applied_at': appliedAt?.toUtc().toIso8601String(),
    };
  }

  static AiActionPlan? tryParse(Object? raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    final id = map['id']?.toString();
    final bookId = map['book_id']?.toString();
    final conversationId = map['conversation_id']?.toString();
    final summary = map['summary']?.toString();
    final createdAt = DateTime.tryParse(map['created_at']?.toString() ?? '');
    final expiresAt = DateTime.tryParse(map['expires_at']?.toString() ?? '');
    final operations = [
      if (map['operations'] is List)
        for (final rawOperation in map['operations'] as List)
          if (AiTransactionOperation.tryParse(rawOperation)
              case final operation?)
            operation,
    ];
    if (id == null ||
        id.isEmpty ||
        bookId == null ||
        bookId.isEmpty ||
        conversationId == null ||
        conversationId.isEmpty ||
        summary == null ||
        createdAt == null ||
        expiresAt == null ||
        operations.isEmpty ||
        operations.any(
          (operation) => !operation.patch.isStructurallyValid,
        )) {
      return null;
    }
    return AiActionPlan(
      id: id,
      bookId: bookId,
      conversationId: conversationId,
      type: AiActionType.fromStorage(map['action_type']?.toString()),
      summary: summary,
      operations: operations,
      status: AiActionPlanStatus.fromStorage(map['status']?.toString()),
      revision: int.tryParse(map['revision']?.toString() ?? '') ?? 0,
      createdAt: createdAt,
      expiresAt: expiresAt,
      errorMessage: map['error_message']?.toString(),
      executionId: map['execution_id']?.toString(),
      executionStartedAt:
          DateTime.tryParse(map['execution_started_at']?.toString() ?? ''),
      appliedAt: DateTime.tryParse(map['applied_at']?.toString() ?? ''),
    );
  }
}

class AiActionException implements Exception {
  const AiActionException(this.message, {this.stale = false});

  final String message;
  final bool stale;

  @override
  String toString() => message;
}

String _dateOnly(DateTime value) {
  final local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

String _displayText(String? value) {
  final text = value?.trim() ?? '';
  return text.isEmpty ? '（空）' : text;
}

Map<String, dynamic>? _asMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return {for (final entry in raw.entries) entry.key.toString(): entry.value};
  }
  return null;
}

String _truncateText(String value, int maxLength) {
  if (value.length <= maxLength) return value;
  return '${value.substring(0, maxLength)}…';
}

PatchValue<T> _patch<T>(
  Object? raw,
  T? Function(Object? value) decode,
) {
  final map = _asMap(raw);
  if (map == null || map['present'] != true) {
    return const PatchValue.absent();
  }
  return PatchValue<T>.present(decode(map['value']));
}
