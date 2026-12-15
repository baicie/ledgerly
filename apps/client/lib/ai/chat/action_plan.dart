import '../../data/ledger_repository.dart';
import 'chat_models.dart';
import 'turn_intent.dart'
    show AiActionPlanPolicyView, AiActionPlanSafetyAmountView, AiRiskLevel;

enum AiActionType {
  updateTransaction,
  deleteTransaction,
  batchUpdateTransaction,
  restoreTransaction,
  createTransaction,
  createBudget,
  updateBudget,
  deleteBudget,
  createCategory,
  updateCategory,
  deleteCategory,
  mergeCategory,
  createAccount,
  updateAccount,
  archiveAccount,
  mergeAccount,
  createRecurringRule,
  updateRecurringRule,
  deleteRecurringRule,
  createMerchantRule,
  updateMerchantRule,
  deleteMerchantRule,
  deleteAttachment,
  relinkAttachment;

  String get wireName => switch (this) {
        updateTransaction => 'update_transaction',
        deleteTransaction => 'delete_transaction',
        batchUpdateTransaction => 'batch_update_transaction',
        restoreTransaction => 'restore_transaction',
        createTransaction => 'create_transaction',
        createBudget => 'create_budget',
        updateBudget => 'update_budget',
        deleteBudget => 'delete_budget',
        createCategory => 'create_category',
        updateCategory => 'update_category',
        deleteCategory => 'delete_category',
        mergeCategory => 'merge_category',
        createAccount => 'create_account',
        updateAccount => 'update_account',
        archiveAccount => 'archive_account',
        mergeAccount => 'merge_account',
        createRecurringRule => 'create_recurring_rule',
        updateRecurringRule => 'update_recurring_rule',
        deleteRecurringRule => 'delete_recurring_rule',
        createMerchantRule => 'create_merchant_rule',
        updateMerchantRule => 'update_merchant_rule',
        deleteMerchantRule => 'delete_merchant_rule',
        deleteAttachment => 'delete_attachment',
        relinkAttachment => 'relink_attachment',
      };

  static AiActionType fromStorage(String? value) {
    return tryParse(value) ?? updateTransaction;
  }

  static AiActionType? tryParse(String? value) {
    return switch (value) {
      'delete_transaction' || 'deleteTransaction' => deleteTransaction,
      'batch_update_transaction' ||
      'batchUpdateTransaction' =>
        batchUpdateTransaction,
      'restore_transaction' || 'restoreTransaction' => restoreTransaction,
      'create_transaction' || 'createTransaction' => createTransaction,
      'create_budget' || 'createBudget' => createBudget,
      'update_budget' || 'updateBudget' => updateBudget,
      'delete_budget' || 'deleteBudget' => deleteBudget,
      'create_category' || 'createCategory' => createCategory,
      'update_category' || 'updateCategory' => updateCategory,
      'delete_category' || 'deleteCategory' => deleteCategory,
      'merge_category' || 'mergeCategory' => mergeCategory,
      'create_account' || 'createAccount' => createAccount,
      'update_account' || 'updateAccount' => updateAccount,
      'archive_account' || 'archiveAccount' => archiveAccount,
      'merge_account' || 'mergeAccount' => mergeAccount,
      'create_recurring_rule' || 'createRecurringRule' => createRecurringRule,
      'update_recurring_rule' || 'updateRecurringRule' => updateRecurringRule,
      'delete_recurring_rule' || 'deleteRecurringRule' => deleteRecurringRule,
      'create_merchant_rule' || 'createMerchantRule' => createMerchantRule,
      'update_merchant_rule' || 'updateMerchantRule' => updateMerchantRule,
      'delete_merchant_rule' || 'deleteMerchantRule' => deleteMerchantRule,
      'delete_attachment' || 'deleteAttachment' => deleteAttachment,
      'relink_attachment' || 'relinkAttachment' => relinkAttachment,
      'update_transaction' || 'updateTransaction' => updateTransaction,
      _ => null,
    };
  }

  bool get isBudget =>
      this == createBudget || this == updateBudget || this == deleteBudget;

  bool get isCategory =>
      this == createCategory ||
      this == updateCategory ||
      this == deleteCategory ||
      this == mergeCategory;

  bool get isAccount =>
      this == createAccount ||
      this == updateAccount ||
      this == archiveAccount ||
      this == mergeAccount;

  bool get isRecurringRule =>
      this == createRecurringRule ||
      this == updateRecurringRule ||
      this == deleteRecurringRule;

  bool get isMerchantRule =>
      this == createMerchantRule ||
      this == updateMerchantRule ||
      this == deleteMerchantRule;

  bool get isDestructive =>
      this == deleteTransaction ||
      this == deleteCategory ||
      this == mergeCategory ||
      this == archiveAccount ||
      this == mergeAccount ||
      this == deleteBudget ||
      this == deleteRecurringRule ||
      this == deleteMerchantRule ||
      this == deleteAttachment;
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

enum AiDataEntity {
  transaction,
  budget,
  category,
  account,
  recurringRule,
  merchantRule,
  attachment;

  static AiDataEntity? tryParse(String? value) {
    for (final entity in values) {
      if (entity.name == value) return entity;
    }
    return null;
  }
}

enum AiDataMutation {
  create,
  update,
  delete,
  archive,
  merge;

  static AiDataMutation? tryParse(String? value) {
    for (final mutation in values) {
      if (mutation.name == value) return mutation;
    }
    return null;
  }
}

class AiDataChange {
  const AiDataChange({
    required this.field,
    required this.before,
    required this.after,
  });

  final String field;
  final String before;
  final String after;

  Map<String, Object?> toJson() {
    return {'field': field, 'before': before, 'after': after};
  }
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

class AiDataOperation {
  const AiDataOperation({
    required this.entity,
    required this.mutation,
    required this.summary,
    this.targetId,
    this.before = const {},
    this.after = const {},
  });

  final AiDataEntity entity;
  final AiDataMutation mutation;
  final String summary;
  final String? targetId;
  final Map<String, Object?> before;
  final Map<String, Object?> after;

  bool get isStructurallyValid {
    if (summary.trim().isEmpty) return false;
    if (mutation == AiDataMutation.create &&
        entity == AiDataEntity.budget &&
        (targetId?.trim().isEmpty ?? true)) {
      return false;
    }
    return switch (mutation) {
      AiDataMutation.create => after.isNotEmpty,
      AiDataMutation.update => targetId?.trim().isNotEmpty == true &&
          before.isNotEmpty &&
          after.isNotEmpty,
      AiDataMutation.delete =>
        targetId?.trim().isNotEmpty == true && before.isNotEmpty,
      AiDataMutation.archive =>
        targetId?.trim().isNotEmpty == true && before.isNotEmpty,
      AiDataMutation.merge => targetId?.trim().isNotEmpty == true &&
          before.isNotEmpty &&
          after['target_account_id']?.toString().trim().isNotEmpty == true,
    };
  }

  List<AiDataChange> get changes {
    final keys = mutation == AiDataMutation.create
        ? after.keys
        : mutation == AiDataMutation.delete ||
                mutation == AiDataMutation.archive
            ? before.keys
            : {
                ...before.keys,
                ...after.keys,
              };
    return [
      for (final key in keys)
        if (_isDisplayedDataField(key) &&
            (mutation != AiDataMutation.update ||
                before[key]?.toString() != after[key]?.toString()))
          AiDataChange(
            field: key,
            before: _displayDataValue(
              key,
              mutation == AiDataMutation.create ? null : before[key],
            ),
            after: _displayDataValue(
              key,
              mutation == AiDataMutation.delete ||
                      mutation == AiDataMutation.archive
                  ? null
                  : after[key],
            ),
          ),
    ];
  }

  Map<String, Object?> toJson() {
    return {
      'entity': entity.name,
      'mutation': mutation.name,
      'summary': summary,
      if (targetId != null) 'target_id': targetId,
      if (before.isNotEmpty) 'before': before,
      if (after.isNotEmpty) 'after': after,
    };
  }

  static AiDataOperation? tryParse(Object? raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    final entity = AiDataEntity.tryParse(map['entity']?.toString());
    final mutation = AiDataMutation.tryParse(map['mutation']?.toString());
    final summary = map['summary']?.toString();
    if (entity == null ||
        mutation == null ||
        summary == null ||
        summary.trim().isEmpty) {
      return null;
    }
    return AiDataOperation(
      entity: entity,
      mutation: mutation,
      summary: summary,
      targetId: map['target_id']?.toString(),
      before: _asMap(map['before']) ?? const {},
      after: _asMap(map['after']) ?? const {},
    );
  }
}

class AiActionPlan
    implements AiActionPlanPolicyView, AiActionPlanSafetyAmountView {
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
    this.dataOperations = const [],
    this.scopeId,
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
  final List<AiDataOperation> dataOperations;
  final String? scopeId;
  final AiActionPlanStatus status;
  final int revision;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? errorMessage;
  final String? executionId;
  final DateTime? executionStartedAt;
  final DateTime? appliedAt;

  int get targetCount => operations.length + dataOperations.length;

  AiRiskLevel get risk {
    if (type.isDestructive) return AiRiskLevel.critical;
    if (type == AiActionType.batchUpdateTransaction || targetCount > 1) {
      return AiRiskLevel.high;
    }
    if (type.isBudget ||
        type.isCategory ||
        type.isAccount ||
        type.isRecurringRule ||
        type.isMerchantRule) {
      return AiRiskLevel.high;
    }
    return AiRiskLevel.medium;
  }

  bool get undoable => switch (type) {
        AiActionType.createCategory ||
        AiActionType.createAccount ||
        AiActionType.deleteCategory ||
        AiActionType.mergeCategory ||
        AiActionType.mergeAccount ||
        AiActionType.deleteAttachment =>
          false,
        _ => true,
      };

  @override
  int get amountMinor {
    var total = BigInt.zero;
    for (final operation in operations) {
      if (operation.patch.amountMinor.isPresent) {
        total += operation.patch.amountMinor.value!.abs();
      }
    }
    for (final operation in dataOperations) {
      final raw = operation.after['amount_minor'];
      final amount = BigInt.tryParse(raw?.toString() ?? '');
      if (amount != null) total += amount.abs();
    }
    if (total > BigInt.from(0x1fffffffffffff)) {
      return 0x1fffffffffffff;
    }
    return total.toInt();
  }

  /// Safety amount covering both sides of every monetary change.
  ///
  /// A 12000-yuan transaction changed to 42 yuan must still be treated as a
  /// 12000-yuan operation by autonomous limits and biometric checks.
  @override
  int get safetyAmountMinor {
    var total = BigInt.zero;
    for (final operation in operations) {
      final rawAfter = operation.patch.amountMinor;
      if (!rawAfter.isPresent || rawAfter.value == null) continue;
      final before = operation.before.amountMinor.abs();
      final after = rawAfter.value!.abs();
      total += before > after ? before : after;
    }
    for (final operation in dataOperations) {
      final before = BigInt.tryParse(
        operation.before['amount_minor']?.toString() ?? '',
      );
      final after = BigInt.tryParse(
        operation.after['amount_minor']?.toString() ?? '',
      );
      if (before != null && after != null) {
        final left = before.abs();
        final right = after.abs();
        total += left > right ? left : right;
      } else if (before != null) {
        total += before.abs();
      } else if (after != null) {
        total += after.abs();
      }
    }
    if (total > BigInt.from(0x1fffffffffffff)) {
      return 0x1fffffffffffff;
    }
    return total.toInt();
  }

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
      dataOperations: dataOperations,
      scopeId: scopeId,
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
    final publicChanges = <Map<String, Object?>>[];
    for (final operation in operations) {
      for (final change in operation.changes) {
        if (_isPrivateModelField(change.field.name)) continue;
        publicChanges.add({
          'field': change.field.name,
          'before': ChatModelProjection.redactText(
            change.before,
            maxLength: 80,
          ),
          'after': ChatModelProjection.redactText(
            change.after,
            maxLength: 80,
          ),
        });
      }
    }
    for (final operation in dataOperations) {
      for (final change in operation.changes) {
        if (_isPrivateModelField(change.field)) continue;
        publicChanges.add({
          'entity': operation.entity.name,
          'mutation': operation.mutation.name,
          'field': change.field,
          'before': ChatModelProjection.redactText(
            change.before,
            maxLength: 80,
          ),
          'after': ChatModelProjection.redactText(
            change.after,
            maxLength: 80,
          ),
        });
      }
    }
    return {
      'status': 'action_plan_ready',
      'confirmation_owner': 'client',
      'next_step': 'render_action_plan_card',
      'do_not_reconfirm': true,
      'action_type': type.wireName,
      'summary': ChatModelProjection.redactText(summary, maxLength: 160),
      'target_count': targetCount,
      'risk': risk.name,
      'undoable': undoable,
      'expires_at': expiresAt.toUtc().toIso8601String(),
      'changes': publicChanges,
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
      'data_operations': [
        for (final operation in dataOperations) operation.toJson(),
      ],
      if (scopeId != null) 'scope_id': scopeId,
      'status': status.name,
      'revision': revision,
      'risk': risk.name,
      'undoable': undoable,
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
    final type = AiActionType.tryParse(map['action_type']?.toString());
    final createdAt = DateTime.tryParse(map['created_at']?.toString() ?? '');
    final expiresAt = DateTime.tryParse(map['expires_at']?.toString() ?? '');
    final rawOperations = map['operations'];
    final rawDataOperations = map['data_operations'];
    if ((rawOperations != null && rawOperations is! List) ||
        (rawDataOperations != null && rawDataOperations is! List)) {
      return null;
    }
    final operations = [
      for (final rawOperation in (rawOperations as List?) ?? const [])
        if (AiTransactionOperation.tryParse(rawOperation) case final operation?)
          operation,
    ];
    final dataOperations = [
      for (final rawOperation in (rawDataOperations as List?) ?? const [])
        if (AiDataOperation.tryParse(rawOperation) case final operation?)
          operation,
    ];
    if (id == null ||
        id.isEmpty ||
        bookId == null ||
        bookId.isEmpty ||
        conversationId == null ||
        conversationId.isEmpty ||
        type == null ||
        summary == null ||
        createdAt == null ||
        expiresAt == null ||
        operations.length != (rawOperations?.length ?? 0) ||
        dataOperations.length != (rawDataOperations?.length ?? 0) ||
        (operations.isEmpty && dataOperations.isEmpty) ||
        operations.any(
          (operation) => !operation.patch.isStructurallyValid,
        ) ||
        dataOperations.any(
          (operation) => !operation.isStructurallyValid,
        ) ||
        !_isPlanShapeValid(type, operations, dataOperations)) {
      return null;
    }
    return AiActionPlan(
      id: id,
      bookId: bookId,
      conversationId: conversationId,
      type: type,
      summary: summary,
      operations: operations,
      dataOperations: dataOperations,
      scopeId: map['scope_id']?.toString(),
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

bool _isPrivateModelField(String key) {
  final lower = key.trim().toLowerCase();
  if (lower == 'id' || lower.endsWith('_id') || lower.endsWith('ids')) {
    return true;
  }
  return const {
    'token',
    'secret',
    'password',
    'path',
    'file_path',
    'transaction_id',
  }.any(lower.contains);
}

bool _isDisplayedDataField(String key) {
  return const {
    'name',
    'type',
    'kind',
    'amount_minor',
    'category_name',
    'parent_name',
    'account_name',
    'to_account_name',
    'description',
    'occurred_at',
    'day_of_month',
    'active',
    'needles',
    'file_name',
    'mime',
    'created_at',
    'archived',
    'target_name',
    'transaction_id',
  }.contains(key);
}

String _displayDataValue(String key, Object? value) {
  if (value == null) return '（空）';
  if (value is List) {
    final items = [
      for (final item in value)
        if (item?.toString().trim().isNotEmpty ?? false)
          item!.toString().trim(),
    ];
    return items.isEmpty ? '（空）' : items.join('、');
  }
  final text = value.toString().trim();
  if (text.isEmpty) return '（空）';
  return switch (key) {
    'amount_minor' => formatChatAmount(BigInt.tryParse(text) ?? BigInt.zero),
    'occurred_at' => text.length >= 10 ? text.substring(0, 10) : text,
    'kind' => switch (text) {
        'expense' => '支出',
        'income' => '收入',
        'transfer' => '转账',
        _ => text,
      },
    'day_of_month' => '每月 $text 日',
    'active' => switch (text) {
        'true' || '1' => '启用',
        'false' || '0' => '停用',
        _ => text,
      },
    'archived' => switch (text) {
        'true' || '1' => '已归档',
        'false' || '0' => '使用中',
        _ => text,
      },
    'type' => switch (text) {
        'expense' => '支出',
        'income' => '收入',
        'asset' => '资产',
        'liability' => '负债',
        _ => text,
      },
    _ => text,
  };
}

bool _isPlanShapeValid(
  AiActionType type,
  List<AiTransactionOperation> operations,
  List<AiDataOperation> dataOperations,
) {
  if (dataOperations.isEmpty) {
    return switch (type) {
      AiActionType.updateTransaction ||
      AiActionType.deleteTransaction =>
        operations.length == 1,
      AiActionType.batchUpdateTransaction => operations.isNotEmpty,
      _ => false,
    };
  }
  if (operations.isNotEmpty || dataOperations.length != 1) return false;
  final operation = dataOperations.single;
  return switch (type) {
    AiActionType.createTransaction =>
      operation.entity == AiDataEntity.transaction &&
          operation.mutation == AiDataMutation.create,
    AiActionType.restoreTransaction =>
      operation.entity == AiDataEntity.transaction &&
          operation.mutation == AiDataMutation.update,
    AiActionType.createBudget => operation.entity == AiDataEntity.budget &&
        operation.mutation == AiDataMutation.create,
    AiActionType.updateBudget => operation.entity == AiDataEntity.budget &&
        operation.mutation == AiDataMutation.update,
    AiActionType.deleteBudget => operation.entity == AiDataEntity.budget &&
        operation.mutation == AiDataMutation.delete,
    AiActionType.createCategory => operation.entity == AiDataEntity.category &&
        operation.mutation == AiDataMutation.create,
    AiActionType.updateCategory => operation.entity == AiDataEntity.category &&
        operation.mutation == AiDataMutation.update,
    AiActionType.deleteCategory => operation.entity == AiDataEntity.category &&
        operation.mutation == AiDataMutation.delete,
    AiActionType.mergeCategory => operation.entity == AiDataEntity.category &&
        operation.mutation == AiDataMutation.merge,
    AiActionType.createAccount => operation.entity == AiDataEntity.account &&
        operation.mutation == AiDataMutation.create,
    AiActionType.updateAccount => operation.entity == AiDataEntity.account &&
        operation.mutation == AiDataMutation.update,
    AiActionType.archiveAccount => operation.entity == AiDataEntity.account &&
        operation.mutation == AiDataMutation.archive,
    AiActionType.mergeAccount => operation.entity == AiDataEntity.account &&
        operation.mutation == AiDataMutation.merge,
    AiActionType.createRecurringRule =>
      operation.entity == AiDataEntity.recurringRule &&
          operation.mutation == AiDataMutation.create,
    AiActionType.updateRecurringRule =>
      operation.entity == AiDataEntity.recurringRule &&
          operation.mutation == AiDataMutation.update,
    AiActionType.deleteRecurringRule =>
      operation.entity == AiDataEntity.recurringRule &&
          operation.mutation == AiDataMutation.delete,
    AiActionType.createMerchantRule =>
      operation.entity == AiDataEntity.merchantRule &&
          operation.mutation == AiDataMutation.create,
    AiActionType.updateMerchantRule =>
      operation.entity == AiDataEntity.merchantRule &&
          operation.mutation == AiDataMutation.update,
    AiActionType.deleteMerchantRule =>
      operation.entity == AiDataEntity.merchantRule &&
          operation.mutation == AiDataMutation.delete,
    AiActionType.deleteAttachment =>
      operation.entity == AiDataEntity.attachment &&
          operation.mutation == AiDataMutation.delete,
    AiActionType.relinkAttachment =>
      operation.entity == AiDataEntity.attachment &&
          operation.mutation == AiDataMutation.update,
    _ => false,
  };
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
