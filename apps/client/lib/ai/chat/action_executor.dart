import 'dart:convert';

import '../../application/ledger_app_service.dart';
import '../../application/merchant_classifier.dart';
import '../../application/merchant_rule_store.dart';
import '../../data/database.dart';
import '../../data/ledger_repository.dart';
import '../../data/local_attachment_repository.dart';
import '../../data/local_budget_repository.dart';
import '../../data/local_recurring_repository.dart';
import '../agent/agent_run.dart';
import 'action_plan.dart';
import 'action_plan_store.dart';

/// Result of the read-only plan check shared by the chat turn and executor.
///
/// Model-facing JSON intentionally contains only a stable status, a public
/// reason and whether re-querying is needed. It never includes ids, account
/// names or raw plan payloads.
class AiActionPreflightResult {
  const AiActionPreflightResult._({
    required this.allowed,
    required this.code,
    required this.publicReason,
    required this.requiresRequery,
    required this.stale,
    this.revision,
    this.beforeAmountMinor,
    this.afterAmountMinor,
  });

  factory AiActionPreflightResult.passed({
    required int revision,
    BigInt? beforeAmountMinor,
    BigInt? afterAmountMinor,
  }) {
    return AiActionPreflightResult._(
      allowed: true,
      code: 'ok',
      publicReason: '修改计划预检通过。',
      requiresRequery: false,
      stale: false,
      revision: revision,
      beforeAmountMinor: beforeAmountMinor,
      afterAmountMinor: afterAmountMinor,
    );
  }

  factory AiActionPreflightResult.failed({
    required String code,
    required String publicReason,
    bool stale = false,
    bool requiresRequery = true,
    int? revision,
  }) {
    return AiActionPreflightResult._(
      allowed: false,
      code: code,
      publicReason: publicReason,
      requiresRequery: requiresRequery,
      stale: stale,
      revision: revision,
    );
  }

  final bool allowed;
  final String code;
  final String publicReason;
  final bool requiresRequery;
  final bool stale;
  final int? revision;
  final BigInt? beforeAmountMinor;
  final BigInt? afterAmountMinor;

  String get status => allowed ? 'preflight_passed' : 'preflight_failed';

  Map<String, Object?> toModelJson() {
    return {
      'status': status,
      'code': code,
      'reason': publicReason,
      'requires_requery': requiresRequery,
      if (!allowed) 'do_not_confirm': true,
      if (!allowed) 'do_not_auto_execute': true,
    };
  }
}

class _PreflightFailure implements Exception {
  const _PreflightFailure(
    this.reason, {
    this.stale = true,
    this.requiresRequery = true,
    this.code = 'preflight_failed',
  });

  final String reason;
  final bool stale;
  final bool requiresRequery;
  final String code;
}

/// Read-only validation of a prepared plan against current storage.
///
/// This deliberately never calls a write service and never simulates a write
/// by applying and rolling it back. Attachments, sync queues and external rules
/// may have side effects outside the database transaction.
class AiActionPlanPreflight {
  AiActionPlanPreflight({
    required LedgerRepository ledgerRepository,
    required AiActionPlanStore planStore,
    required this.bookId,
    LocalBudgetRepository? budgetRepository,
    LocalRecurringRepository? recurringRepository,
    MerchantRuleStore? merchantRuleStore,
    LocalAttachmentRepository? attachmentRepository,
    this.localBudgetWritesEnabled = true,
    DateTime Function()? clock,
  })  : _ledger = ledgerRepository,
        _plans = planStore,
        _budgets = budgetRepository,
        _recurring = recurringRepository,
        _merchantRules = merchantRuleStore,
        _attachments = attachmentRepository,
        _clock = clock ?? DateTime.now;

  final LedgerRepository _ledger;
  final AiActionPlanStore _plans;
  final String bookId;
  final LocalBudgetRepository? _budgets;
  final LocalRecurringRepository? _recurring;
  final MerchantRuleStore? _merchantRules;
  final LocalAttachmentRepository? _attachments;
  final bool localBudgetWritesEnabled;
  final DateTime Function() _clock;

  Future<AiActionPreflightResult> check(
    AiActionPlan plan, {
    String? conversationId,
  }) async {
    var beforeAmount = BigInt.zero;
    var afterAmount = BigInt.zero;
    try {
      final current = await _plans.get(plan.id, bookId: bookId);
      if (current == null) {
        throw const _PreflightFailure('修改计划已不存在，请重新生成。');
      }
      if (current.bookId != plan.bookId || current.bookId != bookId) {
        throw const _PreflightFailure('修改计划不属于当前账本。');
      }
      if (current.conversationId != plan.conversationId ||
          (conversationId != null &&
              current.conversationId != conversationId)) {
        throw const _PreflightFailure('修改计划不属于当前会话。');
      }
      if (current.type != plan.type ||
          current.targetCount != plan.targetCount) {
        throw const _PreflightFailure('修改计划的操作类型或目标数量已变化。');
      }
      if (current.status == AiActionPlanStatus.applied) {
        throw const _PreflightFailure(
          '修改计划已经被执行，不能再次确认。',
          stale: false,
          requiresRequery: false,
          code: 'already_applied',
        );
      }
      if (current.status == AiActionPlanStatus.executing) {
        throw const _PreflightFailure(
          '修改计划正在由另一个执行者处理，请先核对结果。',
          stale: false,
          requiresRequery: true,
          code: 'executing',
        );
      }
      if (current.status != AiActionPlanStatus.awaitingConfirmation &&
          current.status != AiActionPlanStatus.prepared) {
        throw const _PreflightFailure('修改计划已失效，请重新生成。');
      }
      if (current.status != plan.status || current.revision != plan.revision) {
        throw const _PreflightFailure('修改计划在预览后发生了变化，请重新生成。');
      }
      if (!current.expiresAt.isAfter(_clock().toUtc())) {
        throw const _PreflightFailure(
          '修改预览已过期，请重新查询后生成新的计划。',
          code: 'expired',
        );
      }
      if (!_samePlanShape(current, plan) ||
          AiActionPlan.tryParse(current.toJson()) == null) {
        throw const _PreflightFailure('修改计划结构无效，请重新生成。');
      }

      final activeAccounts = await _ledger.listAccounts(bookId);
      final allAccounts =
          await _ledger.listAccounts(bookId, includeArchived: true);
      final amounts = await _checkPlan(
        current,
        activeAccounts: activeAccounts,
        allAccounts: allAccounts,
      );
      beforeAmount = amounts.before;
      afterAmount = amounts.after;
      return AiActionPreflightResult.passed(
        revision: current.revision,
        beforeAmountMinor: beforeAmount,
        afterAmountMinor: afterAmount,
      );
    } on _PreflightFailure catch (error) {
      return AiActionPreflightResult.failed(
        code: error.code,
        publicReason: error.reason,
        stale: error.stale,
        requiresRequery: error.requiresRequery,
        revision: plan.revision,
      );
    } on StaleTransactionException {
      return AiActionPreflightResult.failed(
        code: 'stale_transaction',
        publicReason: '交易在预览后发生了变化，请重新查询并生成新的计划。',
        stale: true,
        revision: plan.revision,
      );
    } catch (_) {
      return AiActionPreflightResult.failed(
        code: 'preflight_unavailable',
        publicReason: '暂时无法完成只读预检，请重新查询后再试。',
        requiresRequery: true,
        revision: plan.revision,
      );
    }
  }

  bool _samePlanShape(AiActionPlan left, AiActionPlan right) {
    if (left.type != right.type ||
        left.targetCount != right.targetCount ||
        left.summary != right.summary ||
        left.scopeId != right.scopeId ||
        left.operations.length != right.operations.length ||
        left.dataOperations.length != right.dataOperations.length) {
      return false;
    }
    return jsonEncode([
              for (final operation in left.operations) operation.toJson(),
            ]) ==
            jsonEncode([
              for (final operation in right.operations) operation.toJson(),
            ]) &&
        jsonEncode([
              for (final operation in left.dataOperations) operation.toJson(),
            ]) ==
            jsonEncode([
              for (final operation in right.dataOperations) operation.toJson(),
            ]);
  }

  Future<({BigInt before, BigInt after})> _checkPlan(
    AiActionPlan plan, {
    required List<Account> activeAccounts,
    required List<Account> allAccounts,
  }) async {
    return switch (plan.type) {
      AiActionType.updateTransaction ||
      AiActionType.batchUpdateTransaction =>
        _checkUpdates(plan, activeAccounts: activeAccounts),
      AiActionType.deleteTransaction => _checkDelete(plan),
      AiActionType.restoreTransaction => _checkRestore(plan),
      AiActionType.createTransaction =>
        _checkTransactionCreate(plan, activeAccounts: activeAccounts),
      AiActionType.createBudget ||
      AiActionType.updateBudget ||
      AiActionType.deleteBudget =>
        _checkBudget(plan, activeAccounts: activeAccounts),
      AiActionType.createCategory ||
      AiActionType.updateCategory ||
      AiActionType.deleteCategory ||
      AiActionType.mergeCategory =>
        _checkCategory(plan, allAccounts: allAccounts),
      AiActionType.createAccount ||
      AiActionType.updateAccount ||
      AiActionType.archiveAccount ||
      AiActionType.mergeAccount =>
        _checkAccount(plan, allAccounts: allAccounts),
      AiActionType.createRecurringRule ||
      AiActionType.updateRecurringRule ||
      AiActionType.deleteRecurringRule =>
        _checkRecurringRule(plan, activeAccounts: activeAccounts),
      AiActionType.createMerchantRule ||
      AiActionType.updateMerchantRule ||
      AiActionType.deleteMerchantRule =>
        _checkMerchantRule(plan),
      AiActionType.deleteAttachment ||
      AiActionType.relinkAttachment =>
        _checkAttachment(plan),
    };
  }

  Future<({BigInt before, BigInt after})> _checkUpdates(
    AiActionPlan plan, {
    required List<Account> activeAccounts,
  }) async {
    if (plan.operations.isEmpty) {
      throw const _PreflightFailure('修改计划没有目标交易。');
    }
    final seen = <String>{};
    var beforeTotal = BigInt.zero;
    var afterTotal = BigInt.zero;
    for (final operation in plan.operations) {
      if (!seen.add(operation.transactionId)) {
        throw const _PreflightFailure('修改计划包含重复的交易目标。');
      }
      final current = await _requireTransaction(operation);
      final update = operation.patch;
      final next = update.apply(current);
      if (next.kind != current.kind) {
        throw const _PreflightFailure('修改计划试图改变交易类型。');
      }
      if (next.amountMinor <= BigInt.zero) {
        throw const _PreflightFailure('修改计划包含无效金额。');
      }
      final complex = !current.isAiEditable ||
          current.kind == TransactionSummaryKind.adjustment ||
          current.entryCount != 2;
      if (complex &&
          (update.amountMinor.isPresent ||
              update.categoryAccountId.isPresent ||
              update.accountId.isPresent ||
              update.toAccountId.isPresent)) {
        throw _PreflightFailure(
          '该交易包含拆分、退款或调整分录，只支持修改日期和备注。',
          stale: false,
          requiresRequery: false,
        );
      }
      if (!complex && update.categoryAccountId.isPresent) {
        final categoryId = update.categoryAccountId.value;
        if (categoryId == null) {
          throw const _PreflightFailure('修改计划包含未知分类目标。');
        }
        _ensureCategory(
          activeAccounts,
          categoryId,
          type: current.kind.name,
        );
      }
      if (!complex && update.accountId.isPresent) {
        final accountId = update.accountId.value;
        if (accountId == null) {
          throw const _PreflightFailure('修改计划包含未知账户目标。');
        }
        _ensureBalanceAccount(activeAccounts, accountId);
      }
      if (!complex && update.toAccountId.isPresent) {
        final toAccountId = update.toAccountId.value;
        if (toAccountId == null) {
          throw const _PreflightFailure('修改计划包含未知转入账户目标。');
        }
        _ensureBalanceAccount(activeAccounts, toAccountId);
      }
      if (update.amountMinor.isPresent) {
        final amount = update.amountMinor.value;
        if (amount == null || amount <= BigInt.zero) {
          throw const _PreflightFailure('修改计划包含未知或无效金额。');
        }
        beforeTotal += current.amountMinor.abs();
        afterTotal += amount.abs();
      }
    }
    return (before: beforeTotal, after: afterTotal);
  }

  Future<({BigInt before, BigInt after})> _checkDelete(
      AiActionPlan plan) async {
    if (plan.operations.length != 1) {
      throw const _PreflightFailure('删除计划必须且只能包含一笔交易。');
    }
    final operation = plan.operations.single;
    final current = await _requireTransaction(operation);
    return (
      before: current.amountMinor.abs(),
      after: current.amountMinor.abs(),
    );
  }

  Future<({BigInt before, BigInt after})> _checkRestore(
      AiActionPlan plan) async {
    final operation = _singleData(plan, AiDataEntity.transaction);
    final targetId = operation.targetId?.trim();
    if (targetId == null || targetId.isEmpty) {
      throw const _PreflightFailure('恢复计划缺少目标交易。');
    }
    final current = await _ledger.getEditableTransaction(
      bookId: bookId,
      transactionId: targetId,
      includeDeleted: true,
    );
    if (current == null ||
        current.bookId != bookId ||
        current.deletedAt == null) {
      throw const _PreflightFailure('交易没有被删除，或已经恢复。');
    }
    final before = AiTransactionSnapshot.tryParse(operation.before);
    if (before == null || !before.matches(current)) {
      throw const _PreflightFailure('交易在删除后发生了变化，请重新生成恢复计划。');
    }
    return (
      before: current.amountMinor.abs(),
      after: current.amountMinor.abs(),
    );
  }

  Future<({BigInt before, BigInt after})> _checkTransactionCreate(
    AiActionPlan plan, {
    required List<Account> activeAccounts,
  }) async {
    final operation = _singleData(plan, AiDataEntity.transaction);
    if (operation.mutation != AiDataMutation.create) {
      throw const _PreflightFailure('新建交易计划的操作类型无效。');
    }
    final after = operation.after;
    final kind = _requiredString(after, 'kind');
    final amount = _requiredMinor(after, 'amount_minor');
    final occurredAt = DateTime.tryParse(
      _requiredString(after, 'occurred_at'),
    );
    if (occurredAt == null) {
      throw const _PreflightFailure('新建交易日期无效。');
    }
    if (kind == 'expense' || kind == 'income') {
      _ensureCategory(
        activeAccounts,
        _requiredString(after, 'category_account_id'),
        type: kind,
      );
      _ensureBalanceAccount(
        activeAccounts,
        _requiredString(after, 'account_id'),
      );
    } else if (kind == 'transfer') {
      final from = _ensureBalanceAccount(
        activeAccounts,
        _requiredString(after, 'account_id'),
      );
      final to = _ensureBalanceAccount(
        activeAccounts,
        _requiredString(after, 'to_account_id'),
      );
      if (from.id == to.id) {
        throw const _PreflightFailure('转账账户无效。');
      }
    } else if (kind == 'split_expense') {
      _ensureBalanceAccount(
          activeAccounts, _requiredString(after, 'account_id'));
      final rawSplits = after['splits'];
      if (rawSplits is! List || rawSplits.length < 2) {
        throw const _PreflightFailure('拆分支出计划缺少至少两个分录。');
      }
      var splitTotal = BigInt.zero;
      for (final raw in rawSplits) {
        if (raw is! Map) {
          throw const _PreflightFailure('拆分支出分录格式无效。');
        }
        final split = Map<String, Object?>.from(raw);
        _ensureCategory(
          activeAccounts,
          _requiredString(split, 'category_account_id'),
          type: 'expense',
        );
        splitTotal += _requiredMinor(split, 'amount_minor');
      }
      if (splitTotal != amount) {
        throw const _PreflightFailure('拆分支出总额与交易金额不一致。');
      }
    } else if (kind == 'refund') {
      _ensureCategory(
        activeAccounts,
        _requiredString(after, 'category_account_id'),
        type: 'expense',
      );
      _ensureBalanceAccount(
        activeAccounts,
        _requiredString(after, 'account_id'),
      );
    } else if (kind == 'adjustment') {
      final rawEntries = after['entries'];
      if (rawEntries is! List || rawEntries.length < 2) {
        throw const _PreflightFailure('调整交易至少需要两个分录。');
      }
      var total = BigInt.zero;
      for (final raw in rawEntries) {
        if (raw is! Map) {
          throw const _PreflightFailure('调整交易分录格式无效。');
        }
        final entry = Map<String, Object?>.from(raw);
        final account = _findAccount(
          activeAccounts,
          _requiredString(entry, 'account_id'),
        );
        if (account == null) {
          throw const _PreflightFailure('调整交易账户已变化。');
        }
        final entryAmount = BigInt.tryParse(
          entry['amount_minor']?.toString() ?? '',
        );
        if (entryAmount == null || entryAmount == BigInt.zero) {
          throw const _PreflightFailure('调整交易分录金额无效。');
        }
        total += entryAmount;
      }
      if (total != BigInt.zero) {
        throw const _PreflightFailure('调整交易借贷不平衡。');
      }
    } else {
      throw const _PreflightFailure('不支持的新建交易类型。');
    }
    return (before: BigInt.zero, after: amount);
  }

  Future<({BigInt before, BigInt after})> _checkBudget(
    AiActionPlan plan, {
    required List<Account> activeAccounts,
  }) async {
    if (!localBudgetWritesEnabled) {
      throw const _PreflightFailure(
        '当前使用远端预算模式，不能写入本地预算。',
        stale: false,
        requiresRequery: false,
      );
    }
    final budgets = _budgets;
    if (budgets == null) {
      throw const _PreflightFailure('预算存储尚未配置。');
    }
    final operation = _singleData(plan, AiDataEntity.budget);
    final before = operation.before;
    final after = operation.after;
    final targetId = operation.targetId?.trim();
    final existingBudgets = await budgets.list(bookId);
    switch (operation.mutation) {
      case AiDataMutation.create:
        if (targetId == null || targetId.isEmpty) {
          throw const _PreflightFailure('新建预算计划缺少目标标识。');
        }
        _requiredString(after, 'name');
        final amount = _requiredMinor(after, 'amount_minor');
        final categoryId = _stringOrNull(after['category_account_id']) ?? '';
        if (categoryId.isNotEmpty) {
          _ensureCategory(activeAccounts, categoryId, type: 'expense');
        }
        if (existingBudgets.any(
          (budget) => budget.categoryAccountId == categoryId,
        )) {
          throw const _PreflightFailure('该分类已经有预算，请重新生成计划。');
        }
        return (before: BigInt.zero, after: amount);
      case AiDataMutation.update:
        final existing = _findBudget(existingBudgets, targetId);
        if (existing == null) {
          throw const _PreflightFailure('预算已不存在，请重新生成计划。');
        }
        _ensureBudgetSnapshot(existing, before);
        _requiredString(after, 'name');
        final amount = _requiredMinor(after, 'amount_minor');
        final categoryId = _stringOrNull(after['category_account_id']) ?? '';
        if (categoryId.isNotEmpty) {
          _ensureCategory(activeAccounts, categoryId, type: 'expense');
        }
        if (existingBudgets.any(
          (budget) =>
              budget.id != existing.id &&
              budget.categoryAccountId == categoryId,
        )) {
          throw const _PreflightFailure('目标分类已经有另一项预算。');
        }
        return (before: existing.amountMinor.abs(), after: amount);
      case AiDataMutation.delete:
        final existing = _findBudget(existingBudgets, targetId);
        if (existing == null) {
          throw const _PreflightFailure('预算已不存在，请重新生成计划。');
        }
        _ensureBudgetSnapshot(existing, before);
        return (
          before: existing.amountMinor.abs(),
          after: existing.amountMinor.abs(),
        );
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const _PreflightFailure('预算不支持归档或合并。');
    }
  }

  Future<({BigInt before, BigInt after})> _checkCategory(
    AiActionPlan plan, {
    required List<Account> allAccounts,
  }) async {
    final operation = _singleData(plan, AiDataEntity.category);
    final after = operation.after;
    final targetId = operation.targetId?.trim();
    switch (operation.mutation) {
      case AiDataMutation.create:
        final type = _requiredString(after, 'type');
        if (type != 'expense' && type != 'income') {
          throw const _PreflightFailure('分类类型无效。');
        }
        _requiredString(after, 'name');
        final parentId = _stringOrNull(after['parent_account_id']);
        if (parentId != null) {
          final parent = _findAccount(allAccounts, parentId);
          if (parent == null ||
              parent.archivedAt != null ||
              parent.type != type ||
              parent.parentAccountId != null) {
            throw const _PreflightFailure('父分类已变化，请重新生成计划。');
          }
        }
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.update:
        final existing = _findAccount(allAccounts, targetId);
        if (existing == null || existing.archivedAt != null) {
          throw const _PreflightFailure('分类已不存在，请重新生成计划。');
        }
        _ensureCategorySnapshot(existing, operation.before);
        _requiredString(after, 'name');
        final parentId = _stringOrNull(after['parent_account_id']);
        if (parentId != null) {
          final parent = _findAccount(allAccounts, parentId);
          if (parent == null ||
              parent.archivedAt != null ||
              parent.id == existing.id ||
              parent.type != existing.type) {
            throw const _PreflightFailure('父分类已变化，请重新生成计划。');
          }
        }
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.delete:
        final existing = _findAccount(allAccounts, targetId);
        if (existing == null || existing.archivedAt != null) {
          throw const _PreflightFailure('分类已不存在，请重新生成计划。');
        }
        _ensureCategorySnapshot(existing, operation.before);
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.archive:
        final existing = _findAccount(allAccounts, targetId);
        if (existing == null) {
          throw const _PreflightFailure('分类已不存在，请重新生成计划。');
        }
        _ensureCategorySnapshot(existing, operation.before);
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.merge:
        final existing = _findAccount(allAccounts, targetId);
        final target = _findAccount(
          allAccounts,
          _stringOrNull(after['target_account_id']),
        );
        if (existing == null ||
            target == null ||
            existing.id == target.id ||
            existing.type != target.type) {
          throw const _PreflightFailure('分类或合并目标已不存在。');
        }
        _ensureCategorySnapshot(existing, operation.before);
        return (before: BigInt.zero, after: BigInt.zero);
    }
  }

  Future<({BigInt before, BigInt after})> _checkAccount(
    AiActionPlan plan, {
    required List<Account> allAccounts,
  }) async {
    final operation = _singleData(plan, AiDataEntity.account);
    final after = operation.after;
    final targetId = operation.targetId?.trim();
    switch (operation.mutation) {
      case AiDataMutation.create:
        final type = _requiredString(after, 'type');
        if (type != 'asset' && type != 'liability') {
          throw const _PreflightFailure('账户类型必须为资产或负债。');
        }
        _requiredString(after, 'name');
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.update:
        final existing = _findAccount(allAccounts, targetId);
        if (existing == null ||
            existing.archivedAt != null ||
            existing.type == 'expense' ||
            existing.type == 'income') {
          throw const _PreflightFailure('账户已不存在，请重新生成计划。');
        }
        _ensureBalanceSnapshot(existing, operation.before);
        _requiredString(after, 'name');
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.delete:
        final existing = _findAccount(allAccounts, targetId);
        if (existing == null) {
          throw const _PreflightFailure('账户已不存在，请重新生成计划。');
        }
        _ensureBalanceSnapshot(existing, operation.before);
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.archive:
        final existing = _findAccount(allAccounts, targetId);
        if (existing == null) {
          throw const _PreflightFailure('账户已不存在，请重新生成计划。');
        }
        _ensureBalanceSnapshot(existing, operation.before);
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.merge:
        final existing = _findAccount(allAccounts, targetId);
        final target = _findAccount(
          allAccounts,
          _stringOrNull(after['target_account_id']),
        );
        if (existing == null ||
            target == null ||
            existing.id == target.id ||
            existing.type != target.type ||
            existing.type == 'expense' ||
            existing.type == 'income') {
          throw const _PreflightFailure('账户或合并目标已不存在，或类型无效。');
        }
        _ensureBalanceSnapshot(existing, operation.before);
        return (before: BigInt.zero, after: BigInt.zero);
    }
  }

  Future<({BigInt before, BigInt after})> _checkRecurringRule(
    AiActionPlan plan, {
    required List<Account> activeAccounts,
  }) async {
    final recurring = _recurring;
    if (recurring == null) {
      throw const _PreflightFailure('周期记账存储尚未配置。');
    }
    final operation = _singleData(plan, AiDataEntity.recurringRule);
    final after = operation.after;
    final targetId = operation.targetId?.trim();
    final rules = await recurring.list(bookId);
    switch (operation.mutation) {
      case AiDataMutation.create:
        final kind = _requiredString(after, 'kind');
        if (kind != 'expense' && kind != 'income') {
          throw const _PreflightFailure('周期记账只支持支出或收入。');
        }
        _ensureCategory(
          activeAccounts,
          _requiredString(after, 'category_account_id'),
          type: kind,
        );
        _ensureBalanceAccount(
          activeAccounts,
          _requiredString(after, 'account_id'),
        );
        _requiredString(after, 'name');
        final amount = _requiredMinor(after, 'amount_minor');
        _requiredDay(after);
        return (before: BigInt.zero, after: amount);
      case AiDataMutation.update:
        final existing = targetId == null
            ? null
            : rules.where((rule) => rule.id == targetId).firstOrNull;
        if (existing == null) {
          throw const _PreflightFailure('周期记账规则已不存在。');
        }
        _ensureRecurringSnapshot(existing, operation.before);
        final kind = _requiredString(after, 'kind');
        if (kind != 'expense' && kind != 'income') {
          throw const _PreflightFailure('周期记账只支持支出或收入。');
        }
        _ensureCategory(
          activeAccounts,
          _requiredString(after, 'category_account_id'),
          type: kind,
        );
        _ensureBalanceAccount(
          activeAccounts,
          _requiredString(after, 'account_id'),
        );
        _requiredString(after, 'name');
        final amount = _requiredMinor(after, 'amount_minor');
        _requiredDay(after);
        return (before: existing.amountMinor.abs(), after: amount);
      case AiDataMutation.delete:
        final existing = targetId == null
            ? null
            : rules.where((rule) => rule.id == targetId).firstOrNull;
        if (existing == null) {
          throw const _PreflightFailure('周期记账规则已不存在。');
        }
        _ensureRecurringSnapshot(existing, operation.before);
        return (
          before: existing.amountMinor.abs(),
          after: existing.amountMinor.abs(),
        );
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const _PreflightFailure('周期规则不支持归档或合并。');
    }
  }

  Future<({BigInt before, BigInt after})> _checkMerchantRule(
    AiActionPlan plan,
  ) async {
    final store = _merchantRules;
    if (store == null) {
      throw const _PreflightFailure('商户规则存储尚未配置。');
    }
    final operation = _singleData(plan, AiDataEntity.merchantRule);
    final after = operation.after;
    final rules = await store.load();
    final targetId = operation.targetId?.trim();
    switch (operation.mutation) {
      case AiDataMutation.create:
        _requiredString(after, 'category_key');
        _requiredStrings(after, 'needles');
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.update:
      case AiDataMutation.delete:
        final existing = targetId == null
            ? null
            : rules.where((rule) => rule.id == targetId).firstOrNull;
        if (existing == null) {
          throw const _PreflightFailure('商户规则已不存在，请重新生成计划。');
        }
        _ensureMerchantSnapshot(existing, operation.before);
        if (operation.mutation == AiDataMutation.update) {
          _requiredString(after, 'category_key');
          _requiredStrings(after, 'needles');
        }
        return (before: BigInt.zero, after: BigInt.zero);
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const _PreflightFailure('商户规则不支持归档或合并。');
    }
  }

  Future<({BigInt before, BigInt after})> _checkAttachment(
    AiActionPlan plan,
  ) async {
    final attachments = _attachments;
    if (attachments == null) {
      throw const _PreflightFailure('附件存储尚未配置。');
    }
    final operation = _singleData(plan, AiDataEntity.attachment);
    final targetId = operation.targetId?.trim();
    if (targetId == null || targetId.isEmpty) {
      throw const _PreflightFailure('附件目标缺失。');
    }
    final existing = await attachments.get(id: targetId, bookId: bookId);
    if (existing == null) {
      throw const _PreflightFailure('附件已不存在，请重新生成计划。');
    }
    if (operation.before['file_name']?.toString() != existing.fileName ||
        operation.before['mime']?.toString() != existing.mime) {
      throw const _PreflightFailure('附件在预览后发生了变化。');
    }
    if (operation.mutation == AiDataMutation.update) {
      final transactionId = _requiredString(operation.after, 'transaction_id');
      final current = await _ledger.getEditableTransaction(
        bookId: bookId,
        transactionId: transactionId,
      );
      if (current == null || current.deletedAt != null) {
        throw const _PreflightFailure('附件关联的交易已不存在。');
      }
    } else if (operation.mutation != AiDataMutation.delete) {
      throw const _PreflightFailure('附件计划只支持删除或重新关联。');
    }
    return (before: BigInt.zero, after: BigInt.zero);
  }

  Future<EditableTransaction> _requireTransaction(
    AiTransactionOperation operation,
  ) async {
    final current = await _ledger.getEditableTransaction(
      bookId: bookId,
      transactionId: operation.transactionId,
    );
    if (current == null || current.deletedAt != null) {
      throw const _PreflightFailure('交易已经不存在，请重新查询。');
    }
    if (current.bookId != bookId) {
      throw const _PreflightFailure('交易不属于当前账本。', stale: false);
    }
    if (current.version != operation.baseVersion ||
        !operation.before.matches(current)) {
      throw const _PreflightFailure('交易在预览后发生了变化，请重新生成计划。');
    }
    return current;
  }

  AiDataOperation _singleData(AiActionPlan plan, AiDataEntity entity) {
    if (plan.operations.isNotEmpty || plan.dataOperations.length != 1) {
      throw const _PreflightFailure('数据修改计划结构无效。');
    }
    final operation = plan.dataOperations.single;
    if (operation.entity != entity || !operation.isStructurallyValid) {
      throw const _PreflightFailure('数据修改计划类型或字段无效。');
    }
    return operation;
  }

  Account _ensureCategory(
    List<Account> accounts,
    String id, {
    String? type,
  }) {
    final account = _findAccount(accounts, id);
    if (account == null ||
        account.archivedAt != null ||
        (account.type != 'expense' && account.type != 'income') ||
        (type != null && account.type != type)) {
      throw const _PreflightFailure('分类已不存在、已归档或类型不匹配。');
    }
    return account;
  }

  Account _ensureBalanceAccount(List<Account> accounts, String id) {
    final account = _findAccount(accounts, id);
    if (account == null ||
        account.archivedAt != null ||
        (account.type != 'asset' && account.type != 'liability')) {
      throw const _PreflightFailure('账户已不存在、已归档或类型无效。');
    }
    return account;
  }

  Account? _findAccount(List<Account> accounts, String? id) {
    if (id == null || id.isEmpty) return null;
    for (final account in accounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  LocalBudgetRecord? _findBudget(
    List<LocalBudgetRecord> budgets,
    String? id,
  ) {
    if (id == null || id.isEmpty) return null;
    for (final budget in budgets) {
      if (budget.id == id) return budget;
    }
    return null;
  }

  void _ensureBudgetSnapshot(
    LocalBudgetRecord current,
    Map<String, Object?> before,
  ) {
    final amount = BigInt.tryParse(before['amount_minor']?.toString() ?? '');
    if (current.name != before['name']?.toString() ||
        current.amountMinor != amount ||
        current.categoryAccountId !=
            (before['category_account_id']?.toString() ?? '')) {
      throw const _PreflightFailure('预算已变化，请重新生成计划。');
    }
  }

  void _ensureCategorySnapshot(
    Account current,
    Map<String, Object?> before,
  ) {
    if (current.bookId != bookId ||
        current.name != before['name']?.toString() ||
        current.type != before['type']?.toString() ||
        current.parentAccountId != _stringOrNull(before['parent_account_id'])) {
      throw const _PreflightFailure('分类已变化，请重新生成计划。');
    }
  }

  void _ensureBalanceSnapshot(
    Account current,
    Map<String, Object?> before,
  ) {
    if (current.bookId != bookId ||
        current.name != before['name']?.toString() ||
        current.type != before['type']?.toString()) {
      throw const _PreflightFailure('账户已变化，请重新生成计划。');
    }
  }

  void _ensureRecurringSnapshot(
    LocalRecurringRule current,
    Map<String, Object?> before,
  ) {
    final amount = BigInt.tryParse(before['amount_minor']?.toString() ?? '');
    if (current.name != before['name']?.toString() ||
        current.kind != before['kind']?.toString() ||
        current.amountMinor != amount ||
        current.categoryAccountId !=
            before['category_account_id']?.toString() ||
        current.accountId != before['account_id']?.toString() ||
        current.dayOfMonth !=
            int.tryParse(before['day_of_month']?.toString() ?? '') ||
        current.active != (_dataBool(before['active']) ?? current.active)) {
      throw const _PreflightFailure('周期记账规则已变化，请重新生成计划。');
    }
  }

  void _ensureMerchantSnapshot(
      MerchantRule current, Map<String, Object?> before) {
    final rawNeedles = before['needles'];
    final needles = rawNeedles is List
        ? [
            for (final item in rawNeedles)
              if (item?.toString().trim().isNotEmpty ?? false)
                item!.toString().trim(),
          ]
        : const <String>[];
    if (current.categoryKey != before['category_key']?.toString() ||
        current.needles.length != needles.length ||
        !Iterable.generate(needles.length)
            .every((index) => current.needles[index] == needles[index])) {
      throw const _PreflightFailure('商户规则已变化，请重新生成计划。');
    }
  }

  String _requiredString(Map<String, Object?> data, String key) {
    final value = data[key]?.toString().trim();
    if (value == null || value.isEmpty) {
      throw _PreflightFailure('修改计划缺少 $key。');
    }
    return value;
  }

  String? _stringOrNull(Object? value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  BigInt _requiredMinor(Map<String, Object?> data, String key) {
    final value = BigInt.tryParse(data[key]?.toString() ?? '');
    if (value == null || value <= BigInt.zero) {
      throw _PreflightFailure('修改计划缺少有效 $key。');
    }
    return value;
  }

  int _requiredDay(Map<String, Object?> data) {
    final day = int.tryParse(data['day_of_month']?.toString() ?? '');
    if (day == null || day < 1 || day > 31) {
      throw const _PreflightFailure('周期记账日期无效。');
    }
    return day;
  }

  List<String> _requiredStrings(Map<String, Object?> data, String key) {
    final raw = data[key];
    if (raw is! List) {
      throw _PreflightFailure('修改计划缺少 $key。');
    }
    final values = [
      for (final item in raw)
        if (item?.toString().trim().isNotEmpty ?? false)
          item!.toString().trim(),
    ];
    if (values.isEmpty) {
      throw _PreflightFailure('修改计划缺少 $key。');
    }
    return values;
  }

  bool? _dataBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = value?.toString().trim().toLowerCase();
    return switch (text) {
      'true' || '1' || 'yes' => true,
      'false' || '0' || 'no' => false,
      _ => null,
    };
  }
}

class AiActionExecutor {
  AiActionExecutor({
    required AppDatabase database,
    required LedgerRepository ledgerRepository,
    required LedgerAppService ledgerAppService,
    required AiActionPlanStore planStore,
    required this.bookId,
    LocalBudgetRepository? budgetRepository,
    LocalRecurringRepository? recurringRepository,
    MerchantRuleStore? merchantRuleStore,
    LocalAttachmentRepository? attachmentRepository,
    this.auditStore,
    this.localBudgetWritesEnabled = true,
    DateTime Function()? clock,
  })  : _ledger = ledgerRepository,
        _db = database,
        _app = ledgerAppService,
        _plans = planStore,
        _budgets = budgetRepository,
        _recurring = recurringRepository,
        _merchantRules = merchantRuleStore,
        _attachments = attachmentRepository,
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final LedgerRepository _ledger;
  final LedgerAppService _app;
  final AiActionPlanStore _plans;
  final LocalBudgetRepository? _budgets;
  final LocalRecurringRepository? _recurring;
  final MerchantRuleStore? _merchantRules;
  final LocalAttachmentRepository? _attachments;
  final AiAuditStore? auditStore;
  final bool localBudgetWritesEnabled;
  final String bookId;
  final DateTime Function() _clock;
  final List<String> _pendingAttachmentByteDeletes = [];

  Future<void> confirm(
    String planId, {
    bool autonomous = false,
    Future<String?> Function(AiActionPlan plan)? autonomousGuard,
  }) async {
    final plan = await _plans.get(planId, bookId: bookId);
    if (plan == null) {
      throw const AiActionException('修改计划不存在，或不属于当前账本。');
    }
    if (plan.bookId != bookId || _app.bookId.value != bookId) {
      throw const AiActionException('账本上下文不一致，已拒绝执行修改计划。');
    }
    if (plan.status == AiActionPlanStatus.applied) return;
    if (plan.status == AiActionPlanStatus.executing) {
      final startedAt = plan.executionStartedAt;
      if (startedAt != null &&
          startedAt.isAfter(
            _clock().toUtc().subtract(const Duration(minutes: 2)),
          )) {
        throw const AiActionException('修改计划正在执行，请稍候。');
      }
      await _plans.markFailed(
        plan.id,
        bookId: bookId,
        message: '上次执行被中断，请重新生成修改计划。',
      );
      throw const AiActionException('上次执行被中断，请重新生成修改计划。');
    }
    if (plan.status != AiActionPlanStatus.awaitingConfirmation) {
      throw AiActionException(_statusMessage(plan.status));
    }
    if (!plan.expiresAt.isAfter(_clock().toUtc())) {
      await _plans.markExpired(plan.id, bookId: bookId);
      throw const AiActionException('修改预览已过期，请重新生成。');
    }
    final preflight = await this.preflight(plan);
    if (!preflight.allowed) {
      await _plans.markPreflightFailed(
        plan.id,
        bookId: bookId,
        expectedRevision: plan.revision,
        message: preflight.publicReason,
        stale: preflight.stale,
      );
      throw AiActionException(
        preflight.publicReason,
        stale: preflight.stale,
      );
    }

    if (autonomous && autonomousGuard != null) {
      final reason = await autonomousGuard(plan);
      if (reason != null) {
        throw AiActionException(reason);
      }
    }

    final executionId = _ledger.newId();
    final claimed = await _plans.markExecuting(
      plan.id,
      bookId: bookId,
      executionId: executionId,
      expectedRevision: plan.revision,
    );
    if (!claimed) {
      final latest = await _plans.get(planId, bookId: bookId);
      if (latest?.status == AiActionPlanStatus.applied) return;
      throw const AiActionException('修改计划当前不可执行，请刷新后重试。');
    }

    try {
      _pendingAttachmentByteDeletes.clear();
      await _db.transaction(() async {
        switch (plan.type) {
          case AiActionType.deleteTransaction:
            await _executeDelete(plan);
          case AiActionType.restoreTransaction:
            await _executeRestoreTransaction(plan);
          case AiActionType.updateTransaction:
          case AiActionType.batchUpdateTransaction:
            await _executeUpdates(plan);
          case AiActionType.createTransaction:
            await _executeTransactionCreate(plan);
          case AiActionType.createBudget:
          case AiActionType.updateBudget:
          case AiActionType.deleteBudget:
            await _executeBudget(plan);
          case AiActionType.createCategory:
          case AiActionType.updateCategory:
          case AiActionType.deleteCategory:
          case AiActionType.mergeCategory:
            await _executeCategory(plan);
          case AiActionType.createAccount:
          case AiActionType.updateAccount:
          case AiActionType.archiveAccount:
          case AiActionType.mergeAccount:
            await _executeAccount(plan);
          case AiActionType.createRecurringRule:
          case AiActionType.updateRecurringRule:
          case AiActionType.deleteRecurringRule:
            await _executeRecurringRule(plan);
          case AiActionType.createMerchantRule:
          case AiActionType.updateMerchantRule:
          case AiActionType.deleteMerchantRule:
            await _executeMerchantRule(plan);
          case AiActionType.deleteAttachment:
          case AiActionType.relinkAttachment:
            await _executeAttachment(plan);
        }
        final applied = await _plans.markApplied(
          plan.id,
          bookId: bookId,
          executionId: executionId,
        );
        if (!applied) {
          throw const AiActionException(
            '修改计划已被删除，账本修改已回滚。',
          );
        }
      });
      for (final relativePath in _pendingAttachmentByteDeletes) {
        try {
          await _attachments?.deleteBytes(relativePath);
        } catch (_) {
          // Metadata removal is the source of truth; orphan bytes are
          // cleaned up by the attachment governance jobs.
        }
      }
      await _recordAudit(
        plan,
        result: 'applied',
        autonomous: autonomous,
      );
    } on StaleTransactionException catch (error) {
      await _plans.markStale(
        plan.id,
        bookId: bookId,
        executionId: executionId,
      );
      await _recordAudit(
        plan,
        result: 'stale',
        autonomous: autonomous,
        failureCode: 'stale_transaction',
      );
      throw AiActionException(error.message, stale: true);
    } on AiActionException catch (error) {
      if (error.stale) {
        await _plans.markStale(
          plan.id,
          bookId: bookId,
          executionId: executionId,
        );
      } else {
        await _plans.markFailed(
          plan.id,
          bookId: bookId,
          message: error.message,
          executionId: executionId,
        );
      }
      await _recordAudit(
        plan,
        result: error.stale ? 'stale' : 'failed',
        autonomous: autonomous,
        failureCode: error.stale ? 'stale' : 'action_exception',
      );
      rethrow;
    } catch (_) {
      const message = '执行修改失败，请检查计划后重试。';
      await _plans.markFailed(
        plan.id,
        bookId: bookId,
        message: message,
        executionId: executionId,
      );
      await _recordAudit(
        plan,
        result: 'failed',
        autonomous: autonomous,
        failureCode: 'execution_exception',
      );
      throw const AiActionException(message);
    }
    _pendingAttachmentByteDeletes.clear();
  }

  Future<void> _recordAudit(
    AiActionPlan plan, {
    required String result,
    required bool autonomous,
    String? failureCode,
  }) async {
    final store = auditStore;
    if (store == null) return;
    try {
      await store.record(
        bookId: bookId,
        conversationId: plan.conversationId,
        planId: plan.id,
        actor: autonomous ? 'agent_auto' : 'user',
        executionMode: autonomous ? 'autonomous' : 'confirm',
        risk: plan.risk.name,
        entity: [
          for (final operation in plan.operations)
            {
              'entity': 'transaction',
              'transaction_id': operation.transactionId,
            },
          for (final operation in plan.dataOperations)
            {
              'entity': operation.entity.name,
              'target_id': operation.targetId,
              'mutation': operation.mutation.name,
            },
        ],
        result: result,
        autonomous: autonomous,
        failureCode: failureCode,
      );
    } catch (_) {}
  }

  Future<void> cancel(String planId) async {
    final plan = await _plans.get(planId, bookId: bookId);
    if (plan == null) {
      throw const AiActionException('修改计划不存在，或不属于当前账本。');
    }
    if (plan.status == AiActionPlanStatus.cancelled ||
        plan.status == AiActionPlanStatus.applied) {
      return;
    }
    if (plan.status != AiActionPlanStatus.awaitingConfirmation) {
      throw AiActionException(_statusMessage(plan.status));
    }
    final cancelled = await _plans.cancel(plan.id, bookId: bookId);
    if (!cancelled) {
      final latest = await _plans.get(plan.id, bookId: bookId);
      if (latest?.status == AiActionPlanStatus.cancelled) return;
      throw AiActionException(
        latest == null ? '修改计划不存在。' : _statusMessage(latest.status),
      );
    }
  }

  /// Read-only validation shared with the chat turn. It never writes or
  /// simulates a write, so attachment and external-rule side effects cannot be
  /// triggered by a preflight attempt.
  Future<AiActionPreflightResult> preflight(
    AiActionPlan plan, {
    String? conversationId,
  }) {
    return AiActionPlanPreflight(
      ledgerRepository: _ledger,
      planStore: _plans,
      bookId: bookId,
      budgetRepository: _budgets,
      recurringRepository: _recurring,
      merchantRuleStore: _merchantRules,
      attachmentRepository: _attachments,
      localBudgetWritesEnabled: localBudgetWritesEnabled,
      clock: _clock,
    ).check(plan, conversationId: conversationId);
  }

  Future<AiActionPreflightResult> preflightById(
    String planId, {
    String? conversationId,
  }) async {
    final plan = await _plans.get(planId, bookId: bookId);
    if (plan == null) {
      return AiActionPreflightResult.failed(
        code: 'not_found',
        publicReason: '修改计划已不存在，请重新生成。',
      );
    }
    return preflight(plan, conversationId: conversationId);
  }

  Future<int> recoverInterrupted() {
    return _plans.recoverInterruptedExecutions(bookId: bookId);
  }

  /// Builds and applies an inverse plan. The inverse is a normal stored plan,
  /// so it has its own CAS, audit trail and idempotent scope.
  Future<AiActionPlan> undo(String planId) async {
    final original = await _plans.get(planId, bookId: bookId);
    if (original == null) {
      throw const AiActionException('修改计划不存在，或不属于当前账本。');
    }
    if (original.status != AiActionPlanStatus.applied) {
      throw const AiActionException('只有已经执行的计划可以撤销。');
    }
    if (!original.undoable) {
      throw const AiActionException('该操作不支持自动撤销，请手动恢复。');
    }
    final existingUndo = await _plans.findAppliedUndo(
      original.id,
      bookId: bookId,
    );
    if (existingUndo != null) return existingUndo;
    final inverse = await _buildUndoPlan(original);
    await confirm(inverse.id);
    return (await _plans.get(inverse.id, bookId: bookId)) ?? inverse;
  }

  Future<AiActionPlan> _buildUndoPlan(AiActionPlan original) async {
    final scopeId = 'undo:${original.id}';
    final summary = '撤销：${original.summary}';
    switch (original.type) {
      case AiActionType.createTransaction:
        final current = await _ledger.findTransactionBySourceEventFingerprint(
          bookId,
          'ai:$bookId:${original.id}',
          includeDeleted: true,
        );
        if (current == null) {
          throw const AiActionException('新建交易已经不存在，无需撤销。');
        }
        if (current.deletedAt == null) {
          return _plans.createDeletePlan(
            conversationId: original.conversationId,
            bookId: bookId,
            target: current,
          );
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.restoreTransaction,
          summary: '撤销：恢复被删除的交易',
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.transaction,
              mutation: AiDataMutation.update,
              targetId: current.id,
              summary: '恢复交易',
              before: AiTransactionSnapshot.fromEditable(current).toJson(),
              after: const {'restored': true},
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.deleteTransaction:
        final current = await _ledger.getEditableTransaction(
          bookId: bookId,
          transactionId: original.operations.single.transactionId,
          includeDeleted: true,
        );
        if (current == null || current.deletedAt == null) {
          throw const AiActionException('交易不存在或已经恢复。');
        }
        return _plans.createRestorePlan(
          conversationId: original.conversationId,
          bookId: bookId,
          target: current,
          scopeId: scopeId,
        );
      case AiActionType.restoreTransaction:
        final current = await _ledger.getEditableTransaction(
          bookId: bookId,
          transactionId: original.dataOperations.single.targetId!,
          includeDeleted: true,
        );
        if (current == null || current.deletedAt != null) {
          throw const AiActionException('交易不存在或已经删除。');
        }
        return _plans.createDeletePlan(
          conversationId: original.conversationId,
          bookId: bookId,
          target: current,
        );
      case AiActionType.updateTransaction:
      case AiActionType.batchUpdateTransaction:
        final operations = <AiTransactionOperation>[];
        for (final beforeOperation in original.operations) {
          final current = await _ledger.getEditableTransaction(
            bookId: bookId,
            transactionId: beforeOperation.transactionId,
          );
          if (current == null || current.deletedAt != null) {
            throw const AiActionException('交易已经不存在。', stale: true);
          }
          final before = beforeOperation.before;
          operations.add(
            AiTransactionOperation(
              transactionId: current.id,
              baseVersion: current.version,
              before: AiTransactionSnapshot.fromEditable(current),
              patch: AiTransactionPatch(
                occurredAt: PatchValue<DateTime>.present(before.occurredAt),
                amountMinor: PatchValue<BigInt>.present(before.amountMinor),
                description: PatchValue<String?>.present(before.description),
                categoryAccountId: before.categoryAccountId == null
                    ? const PatchValue<String>.absent()
                    : PatchValue<String>.present(
                        before.categoryAccountId!,
                      ),
                accountId: before.accountId == null
                    ? const PatchValue<String>.absent()
                    : PatchValue<String>.present(before.accountId!),
                toAccountId: before.toAccountId == null
                    ? const PatchValue<String>.absent()
                    : PatchValue<String>.present(before.toAccountId!),
              ),
            ),
          );
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: operations.length == 1
              ? AiActionType.updateTransaction
              : AiActionType.batchUpdateTransaction,
          summary: summary,
          operations: operations,
          scopeId: scopeId,
        );
      case AiActionType.createBudget:
        final target = await _requireBudget(
          original.dataOperations.single.targetId,
        );
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.deleteBudget,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.budget,
              mutation: AiDataMutation.delete,
              targetId: target.id,
              summary: summary,
              before: _budgetSnapshot(target),
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.updateBudget:
        final target = await _requireBudget(
          original.dataOperations.single.targetId,
        );
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.updateBudget,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.budget,
              mutation: AiDataMutation.update,
              targetId: target.id,
              summary: summary,
              before: _budgetSnapshot(target),
              after: original.dataOperations.single.before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.deleteBudget:
        final before = original.dataOperations.single.before;
        final targetId = original.dataOperations.single.targetId!;
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.createBudget,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.budget,
              mutation: AiDataMutation.create,
              targetId: targetId,
              summary: summary,
              after: before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.createRecurringRule:
        final target =
            await _findRecurringForUndo(original.dataOperations.single.after);
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.deleteRecurringRule,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.recurringRule,
              mutation: AiDataMutation.delete,
              targetId: target.id,
              summary: summary,
              before: _recurringSnapshot(target),
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.updateRecurringRule:
        final target = await _requireRecurringRule(
          _recurring!,
          original.dataOperations.single.targetId,
        );
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.updateRecurringRule,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.recurringRule,
              mutation: AiDataMutation.update,
              targetId: target.id,
              summary: summary,
              before: _recurringSnapshot(target),
              after: original.dataOperations.single.before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.deleteRecurringRule:
        final before = original.dataOperations.single.before;
        final targetId = original.dataOperations.single.targetId!;
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.createRecurringRule,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.recurringRule,
              mutation: AiDataMutation.create,
              targetId: targetId,
              summary: summary,
              after: before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.createMerchantRule:
        final target = _findMerchantRule(
          await _merchantRules!.load(),
          original.dataOperations.single.targetId,
        );
        if (target == null) {
          throw const AiActionException('商户规则不存在。');
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.deleteMerchantRule,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.merchantRule,
              mutation: AiDataMutation.delete,
              targetId: target.id,
              summary: summary,
              before: _merchantSnapshot(target),
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.updateMerchantRule:
        final target = _findMerchantRule(
          await _merchantRules!.load(),
          original.dataOperations.single.targetId,
        );
        if (target == null) {
          throw const AiActionException('商户规则不存在。');
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.updateMerchantRule,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.merchantRule,
              mutation: AiDataMutation.update,
              targetId: target.id,
              summary: summary,
              before: _merchantSnapshot(target),
              after: original.dataOperations.single.before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.deleteMerchantRule:
        final before = original.dataOperations.single.before;
        final targetId = original.dataOperations.single.targetId!;
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.createMerchantRule,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.merchantRule,
              mutation: AiDataMutation.create,
              targetId: targetId,
              summary: summary,
              after: before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.updateCategory:
      case AiActionType.updateAccount:
        final operation = original.dataOperations.single;
        final current = (await _ledger.listAccounts(bookId))
            .where((account) => account.id == operation.targetId)
            .firstOrNull;
        if (current == null) {
          throw const AiActionException('目标账户或分类不存在。');
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: original.type,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: operation.entity,
              mutation: AiDataMutation.update,
              targetId: current.id,
              summary: summary,
              before: {
                'name': current.name,
                'type': current.type,
                'parent_account_id': current.parentAccountId,
              },
              after: operation.before,
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.archiveAccount:
        final operation = original.dataOperations.single;
        final current = (await _ledger.listAccounts(
          bookId,
          includeArchived: true,
        ))
            .where((account) => account.id == operation.targetId)
            .firstOrNull;
        if (current == null) {
          throw const AiActionException('账户不存在。');
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.archiveAccount,
          summary: '撤销归档：${current.name}',
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.account,
              mutation: AiDataMutation.archive,
              targetId: current.id,
              summary: summary,
              before: {'name': current.name, 'type': current.type},
              after: const {'archived': false},
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.relinkAttachment:
        final operation = original.dataOperations.single;
        final current = await _attachments?.get(
          id: operation.targetId!,
          bookId: bookId,
        );
        if (current == null) {
          throw const AiActionException('附件不存在。');
        }
        return _plans.createRawPlan(
          conversationId: original.conversationId,
          bookId: bookId,
          type: AiActionType.relinkAttachment,
          summary: summary,
          dataOperations: [
            AiDataOperation(
              entity: AiDataEntity.attachment,
              mutation: AiDataMutation.update,
              targetId: current.id,
              summary: summary,
              before: {
                'file_name': current.fileName,
                'mime': current.mime,
                'transaction_id': current.transactionId,
              },
              after: {
                'transaction_id': operation.before['transaction_id'] ?? '',
              },
            ),
          ],
          scopeId: scopeId,
        );
      case AiActionType.createCategory:
      case AiActionType.createAccount:
      case AiActionType.deleteCategory:
      case AiActionType.mergeCategory:
      case AiActionType.mergeAccount:
      case AiActionType.deleteAttachment:
        throw const AiActionException('该操作不支持自动撤销，请手动恢复。');
    }
  }

  Map<String, Object?> _budgetSnapshot(LocalBudgetRecord budget) {
    return {
      'name': budget.name,
      'amount_minor': budget.amountMinor.toString(),
      'category_account_id': budget.categoryAccountId,
    };
  }

  Map<String, Object?> _recurringSnapshot(LocalRecurringRule rule) {
    return {
      'name': rule.name,
      'kind': rule.kind,
      'amount_minor': rule.amountMinor.toString(),
      'category_account_id': rule.categoryAccountId,
      'account_id': rule.accountId,
      'day_of_month': rule.dayOfMonth,
      'active': rule.active,
    };
  }

  Map<String, Object?> _merchantSnapshot(MerchantRule rule) {
    return {
      'category_key': rule.categoryKey,
      'needles': rule.needles,
    };
  }

  Future<LocalRecurringRule> _findRecurringForUndo(
    Map<String, Object?> after,
  ) async {
    final recurring = _recurring;
    if (recurring == null) {
      throw const AiActionException('周期记账存储尚未配置。');
    }
    final rules = await recurring.list(bookId);
    final matches = [
      for (final rule in rules)
        if (rule.name == after['name']?.toString() &&
            rule.kind == after['kind']?.toString() &&
            rule.amountMinor ==
                BigInt.tryParse(after['amount_minor']?.toString() ?? '') &&
            rule.categoryAccountId ==
                after['category_account_id']?.toString() &&
            rule.accountId == after['account_id']?.toString() &&
            rule.dayOfMonth ==
                int.tryParse(after['day_of_month']?.toString() ?? ''))
          rule,
    ];
    if (matches.isEmpty) {
      throw const AiActionException('周期规则已经不存在。');
    }
    return matches.last;
  }

  Future<void> _executeTransactionCreate(AiActionPlan plan) async {
    final operation = _singleDataOperation(plan, AiDataEntity.transaction);
    if (operation.mutation != AiDataMutation.create) {
      throw const AiActionException('新建交易计划无效。');
    }
    final after = operation.after;
    final kind = _requiredDataString(after, 'kind');
    final occurredAt = DateTime.tryParse(
      _requiredDataString(after, 'occurred_at'),
    );
    final amountMinor = _requiredDataMinor(after, 'amount_minor');
    final description = _dataStringOrNull(after['description']);
    if (occurredAt == null) {
      throw const AiActionException('新建交易日期无效。');
    }
    if (amountMinor <= BigInt.zero) {
      throw const AiActionException('金额必须大于 0。');
    }

    final accounts = await _ledger.listAccounts(bookId);
    final accountsById = {for (final account in accounts) account.id: account};
    switch (kind) {
      case 'expense':
      case 'income':
        final category =
            accountsById[_requiredDataString(after, 'category_account_id')];
        final account = accountsById[_requiredDataString(after, 'account_id')];
        if (category == null || category.type != kind) {
          throw const AiActionException(
            '分类已不存在或类型不匹配。',
            stale: true,
          );
        }
        if (account == null ||
            (account.type != 'asset' && account.type != 'liability')) {
          throw const AiActionException('账户已不存在。', stale: true);
        }
        if (kind == 'expense') {
          await _app.createExpense(
            expenseAccountId: category.id,
            fundingAccountId: account.id,
            amountMinor: amountMinor,
            description: description,
            occurredAt: occurredAt,
            source: 'ai_agent',
            clientEventId: plan.id,
            sourceEventFingerprint: 'ai:${plan.bookId}:${plan.id}',
          );
        } else {
          await _app.createIncome(
            incomeAccountId: category.id,
            depositAccountId: account.id,
            amountMinor: amountMinor,
            description: description,
            occurredAt: occurredAt,
            source: 'ai_agent',
            clientEventId: plan.id,
            sourceEventFingerprint: 'ai:${plan.bookId}:${plan.id}',
          );
        }
      case 'transfer':
        final from = accountsById[_requiredDataString(after, 'account_id')];
        final to = accountsById[_requiredDataString(after, 'to_account_id')];
        bool isBalance(Account? account) =>
            account?.type == 'asset' || account?.type == 'liability';
        if (!isBalance(from) || !isBalance(to) || from!.id == to!.id) {
          throw const AiActionException('转账账户无效。', stale: true);
        }
        await _app.createTransfer(
          fromAccountId: from.id,
          toAccountId: to.id,
          amountMinor: amountMinor,
          description: description,
          occurredAt: occurredAt,
          source: 'ai_agent',
          clientEventId: plan.id,
          sourceEventFingerprint: 'ai:${plan.bookId}:${plan.id}',
        );
      case 'split_expense':
        final funding = accountsById[_requiredDataString(after, 'account_id')];
        if (funding == null ||
            (funding.type != 'asset' && funding.type != 'liability')) {
          throw const AiActionException('拆分支出付款账户无效。', stale: true);
        }
        final rawSplits = after['splits'];
        if (rawSplits is! List || rawSplits.length < 2) {
          throw const AiActionException('拆分支出计划缺少至少两个分录。');
        }
        final splits = <({String expenseAccountId, BigInt amountMinor})>[];
        for (final raw in rawSplits) {
          if (raw is! Map) {
            throw const AiActionException('拆分支出分录格式无效。');
          }
          final split = Map<String, Object?>.from(raw);
          final category =
              accountsById[_requiredDataString(split, 'category_account_id')];
          final splitAmount = BigInt.tryParse(
            split['amount_minor']?.toString() ?? '',
          );
          if (category == null || category.type != 'expense') {
            throw const AiActionException(
              '拆分支出分类已变化，请重新生成计划。',
              stale: true,
            );
          }
          if (splitAmount == null || splitAmount <= BigInt.zero) {
            throw const AiActionException('拆分支出金额无效。');
          }
          splits.add((
            expenseAccountId: category.id,
            amountMinor: splitAmount,
          ));
        }
        await _app.createSplitExpense(
          fundingAccountId: funding.id,
          splits: splits,
          description: description,
          occurredAt: occurredAt,
          source: 'ai_agent',
          clientEventId: plan.id,
          sourceEventFingerprint: 'ai:${plan.bookId}:${plan.id}',
        );
      case 'refund':
        final category =
            accountsById[_requiredDataString(after, 'category_account_id')];
        final account = accountsById[_requiredDataString(after, 'account_id')];
        if (category == null || category.type != 'expense') {
          throw const AiActionException(
            '退款分类已变化，请重新生成计划。',
            stale: true,
          );
        }
        if (account == null ||
            (account.type != 'asset' && account.type != 'liability')) {
          throw const AiActionException('退款账户无效。', stale: true);
        }
        await _app.createRefund(
          expenseAccountId: category.id,
          refundToAccountId: account.id,
          amountMinor: amountMinor,
          description: description,
          occurredAt: occurredAt,
          source: 'ai_agent',
          clientEventId: plan.id,
          sourceEventFingerprint: 'ai:${plan.bookId}:${plan.id}',
        );
      case 'adjustment':
        final rawEntries = after['entries'];
        if (rawEntries is! List || rawEntries.length < 2) {
          throw const AiActionException('调整交易至少需要两个分录。');
        }
        final entries = <({String accountId, BigInt amountMinor})>[];
        var total = BigInt.zero;
        for (final raw in rawEntries) {
          if (raw is! Map) {
            throw const AiActionException('调整交易分录格式无效。');
          }
          final entry = Map<String, Object?>.from(raw);
          final accountId = entry['account_id']?.toString().trim();
          final account = accountId == null ? null : accountsById[accountId];
          final amount = BigInt.tryParse(
            entry['amount_minor']?.toString() ?? '',
          );
          if (account == null) {
            throw const AiActionException(
              '调整交易账户已变化，请重新生成计划。',
              stale: true,
            );
          }
          if (amount == null || amount == BigInt.zero) {
            throw const AiActionException('调整交易分录金额无效。');
          }
          total += amount;
          entries.add((accountId: account.id, amountMinor: amount));
        }
        if (total != BigInt.zero) {
          throw const AiActionException('调整交易借贷不平衡。');
        }
        await _app.createAdjustmentFromAi(
          entries: entries,
          occurredAt: occurredAt,
          description: description,
          source: 'ai_adjustment',
          clientEventId: plan.id,
          sourceEventFingerprint: 'ai:${plan.bookId}:${plan.id}',
        );
      default:
        throw const AiActionException('不支持的新建交易类型。');
    }
  }

  Future<void> _executeBudget(AiActionPlan plan) async {
    if (!localBudgetWritesEnabled) {
      throw const AiActionException(
        '当前使用远端预算模式，AI 不能写入本地预算。',
      );
    }
    final budgets = _budgets;
    if (budgets == null) {
      throw const AiActionException('预算存储尚未配置。');
    }
    final operation = _singleDataOperation(plan, AiDataEntity.budget);
    final targetId = operation.targetId?.trim();
    final after = operation.after;
    final before = operation.before;
    switch (operation.mutation) {
      case AiDataMutation.create:
        if (targetId == null || targetId.isEmpty) {
          throw const AiActionException('新建预算计划缺少目标标识。');
        }
        final categoryId =
            _dataStringOrNull(after['category_account_id']) ?? '';
        await _validateBudgetCategory(categoryId);
        final existingBudgets = await budgets.list(bookId);
        if (existingBudgets.any(
          (budget) => budget.categoryAccountId == categoryId,
        )) {
          throw const AiActionException(
            '该分类已经有预算，请重新生成计划。',
            stale: true,
          );
        }
        await _app.createBudget(
          id: targetId,
          name: _requiredDataString(after, 'name'),
          amountMinor: _requiredDataMinor(after, 'amount_minor'),
          categoryAccountId: categoryId,
        );
      case AiDataMutation.update:
        final existing = await _requireBudget(targetId);
        _validateBudgetSnapshot(existing, before);
        final categoryId =
            _dataStringOrNull(after['category_account_id']) ?? '';
        await _validateBudgetCategory(categoryId);
        final existingBudgets = await budgets.list(bookId);
        if (existingBudgets.any(
          (budget) =>
              budget.id != existing.id &&
              budget.categoryAccountId == categoryId,
        )) {
          throw const AiActionException(
            '目标分类已经有另一项预算，请重新生成计划。',
            stale: true,
          );
        }
        await _app.updateBudget(
          id: existing.id,
          name: _requiredDataString(after, 'name'),
          amountMinor: _requiredDataMinor(after, 'amount_minor'),
          categoryAccountId: categoryId,
        );
      case AiDataMutation.delete:
        final existing = await _requireBudget(targetId);
        _validateBudgetSnapshot(existing, before);
        await _app.deleteBudget(existing.id);
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const AiActionException('预算不支持归档或合并。');
    }
  }

  Future<void> _executeCategory(AiActionPlan plan) async {
    final operation = _singleDataOperation(plan, AiDataEntity.category);
    final accounts = await _ledger.listAccounts(bookId);
    final after = operation.after;
    switch (operation.mutation) {
      case AiDataMutation.create:
        final type = _requiredDataString(after, 'type');
        if (type != 'expense' && type != 'income') {
          throw const AiActionException('分类类型无效。');
        }
        final parentId = _dataStringOrNull(after['parent_account_id']);
        if (parentId != null) {
          final parent =
              accounts.where((account) => account.id == parentId).firstOrNull;
          if (parent == null ||
              parent.type != type ||
              parent.parentAccountId != null) {
            throw const AiActionException(
              '父分类已变化，请重新生成计划。',
              stale: true,
            );
          }
        }
        await _app.createCategory(
          name: _requiredDataString(after, 'name'),
          type: type,
          parentCategoryId: parentId,
        );
      case AiDataMutation.update:
        final existing = _findAccount(accounts, operation.targetId);
        if (existing == null) {
          throw const AiActionException(
            '分类已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateCategorySnapshot(existing, operation.before);
        final parentId = _dataStringOrNull(after['parent_account_id']);
        await _app.updateCategory(
          categoryId: existing.id,
          name: _requiredDataString(after, 'name'),
          parentCategoryId: parentId,
        );
      case AiDataMutation.delete:
        final existing = _findAccount(accounts, operation.targetId);
        if (existing == null) {
          throw const AiActionException(
            '分类已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateCategorySnapshot(existing, operation.before);
        try {
          await _app.deleteCategory(existing.id);
        } on StateError catch (error) {
          throw AiActionException(error.message, stale: true);
        } on CategoryValidationException catch (error) {
          throw AiActionException(error.message, stale: true);
        }
      case AiDataMutation.archive:
        final existing = _findAccount(accounts, operation.targetId);
        if (existing == null) {
          throw const AiActionException(
            '分类已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateCategorySnapshot(existing, operation.before);
        await _app.archiveAccount(
          existing.id,
          archived: _dataBool(operation.after['archived']) ?? true,
        );
      case AiDataMutation.merge:
        final existing = _findAccount(accounts, operation.targetId);
        final targetId = _dataStringOrNull(after['target_account_id']);
        final target = _findAccount(accounts, targetId);
        if (existing == null || target == null) {
          throw const AiActionException(
            '分类或合并目标已不存在，请重新生成计划。',
            stale: true,
          );
        }
        if (existing.id == target.id || existing.type != target.type) {
          throw const AiActionException('分类合并目标无效。', stale: true);
        }
        _validateCategorySnapshot(existing, operation.before);
        await _app.mergeCategories(
          sourceId: existing.id,
          targetId: target.id,
        );
    }
  }

  Future<void> _executeAccount(AiActionPlan plan) async {
    final operation = _singleDataOperation(plan, AiDataEntity.account);
    final accounts = await _ledger.listAccounts(bookId, includeArchived: true);
    final after = operation.after;
    switch (operation.mutation) {
      case AiDataMutation.create:
        final type = _requiredDataString(after, 'type');
        if (type != 'asset' && type != 'liability') {
          throw const AiActionException('账户类型必须为资产或负债。');
        }
        try {
          await _app.createAccount(
            name: _requiredDataString(after, 'name'),
            type: type,
          );
        } on AccountNameConflictException catch (error) {
          throw AiActionException(error.message, stale: true);
        } on ArgumentError catch (error) {
          throw AiActionException(
            error.message?.toString() ?? '账户名称不合法。',
            stale: true,
          );
        }
      case AiDataMutation.update:
        final existing = _findAccount(accounts, operation.targetId);
        if (existing == null ||
            existing.type == 'expense' ||
            existing.type == 'income' ||
            existing.type != operation.before['type']?.toString() ||
            existing.name != operation.before['name']?.toString()) {
          throw const AiActionException(
            '账户已变化，请重新生成计划。',
            stale: true,
          );
        }
        try {
          await _app.renameAccount(
            accountId: existing.id,
            name: _requiredDataString(after, 'name'),
          );
        } on AccountNameConflictException catch (error) {
          throw AiActionException(error.message, stale: true);
        } on ArgumentError catch (error) {
          throw AiActionException(
            error.message?.toString() ?? '账户名称不合法。',
            stale: true,
          );
        }
      case AiDataMutation.delete:
        final existing = _findAccount(accounts, operation.targetId);
        if (existing == null) {
          throw const AiActionException(
            '账户已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateBalanceAccountSnapshot(existing, operation.before);
        try {
          await _app.deleteAccount(existing.id);
        } on StateError catch (error) {
          throw AiActionException(error.message, stale: true);
        }
      case AiDataMutation.archive:
        final existing = _findAccount(accounts, operation.targetId);
        if (existing == null) {
          throw const AiActionException(
            '账户已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateBalanceAccountSnapshot(existing, operation.before);
        await _app.archiveAccount(
          existing.id,
          archived: _dataBool(operation.after['archived']) ?? true,
        );
      case AiDataMutation.merge:
        final existing = _findAccount(accounts, operation.targetId);
        final target = _findAccount(
          accounts,
          _dataStringOrNull(after['target_account_id']),
        );
        if (existing == null || target == null) {
          throw const AiActionException(
            '账户或合并目标已不存在，请重新生成计划。',
            stale: true,
          );
        }
        if (existing.id == target.id ||
            existing.type != target.type ||
            existing.type == 'expense' ||
            existing.type == 'income') {
          throw const AiActionException('账户合并目标无效。', stale: true);
        }
        _validateBalanceAccountSnapshot(existing, operation.before);
        await _app.mergeAccounts(
          sourceId: existing.id,
          targetId: target.id,
        );
    }
  }

  Future<void> _executeRecurringRule(AiActionPlan plan) async {
    final recurring = _recurring;
    if (recurring == null) {
      throw const AiActionException('周期记账存储尚未配置。');
    }
    final operation = _singleDataOperation(plan, AiDataEntity.recurringRule);
    final targetId = operation.targetId?.trim();
    final after = operation.after;
    final before = operation.before;
    switch (operation.mutation) {
      case AiDataMutation.create:
        await _validateRecurringReferences(after);
        await recurring.insert(
          bookId: bookId,
          name: _requiredDataString(after, 'name'),
          kind: _recurringKind(after),
          amountMinor: _requiredDataMinor(after, 'amount_minor'),
          categoryAccountId: _requiredDataString(
            after,
            'category_account_id',
          ),
          accountId: _requiredDataString(after, 'account_id'),
          dayOfMonth: _requiredDataDay(after),
        );
      case AiDataMutation.update:
        final existing = await _requireRecurringRule(recurring, targetId);
        _validateRecurringSnapshot(existing, before);
        await _validateRecurringReferences(after);
        await recurring.update(
          id: existing.id,
          bookId: bookId,
          name: _requiredDataString(after, 'name'),
          kind: _recurringKind(after),
          amountMinor: _requiredDataMinor(after, 'amount_minor'),
          categoryAccountId: _requiredDataString(
            after,
            'category_account_id',
          ),
          accountId: _requiredDataString(after, 'account_id'),
          dayOfMonth: _requiredDataDay(after),
          active: _dataBool(after['active']) ?? existing.active,
        );
      case AiDataMutation.delete:
        final existing = await _requireRecurringRule(recurring, targetId);
        _validateRecurringSnapshot(existing, before);
        await recurring.deleteForBook(id: existing.id, bookId: bookId);
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const AiActionException('周期规则不支持归档或合并。');
    }
  }

  Future<void> _executeMerchantRule(AiActionPlan plan) async {
    final store = _merchantRules;
    if (store == null) {
      throw const AiActionException('商户规则存储尚未配置。');
    }
    final operation = _singleDataOperation(plan, AiDataEntity.merchantRule);
    final targetId = operation.targetId?.trim();
    final after = operation.after;
    final before = operation.before;
    switch (operation.mutation) {
      case AiDataMutation.create:
        final rule = MerchantRule(
          id: targetId?.isNotEmpty == true ? targetId : _ledger.newId(),
          categoryKey: _requiredDataString(after, 'category_key'),
          needles: _requiredStringList(after, 'needles'),
        );
        await store.add(rule);
      case AiDataMutation.update:
        final rules = await store.load();
        final existing = _findMerchantRule(rules, targetId);
        if (existing == null) {
          throw const AiActionException(
            '商户规则已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateMerchantRuleSnapshot(existing, before);
        await store.update(
          MerchantRule(
            id: existing.id,
            categoryKey: _requiredDataString(after, 'category_key'),
            needles: _requiredStringList(after, 'needles'),
          ),
        );
      case AiDataMutation.delete:
        final rules = await store.load();
        final existing = _findMerchantRule(rules, targetId);
        if (existing == null) {
          throw const AiActionException(
            '商户规则已不存在，请重新生成计划。',
            stale: true,
          );
        }
        _validateMerchantRuleSnapshot(existing, before);
        await store.remove(existing.id!);
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const AiActionException('商户规则不支持归档或合并。');
    }
  }

  Future<void> _executeAttachment(AiActionPlan plan) async {
    final attachments = _attachments;
    if (attachments == null) {
      throw const AiActionException('附件存储尚未配置。');
    }
    final operation = _singleDataOperation(plan, AiDataEntity.attachment);
    final targetId = operation.targetId?.trim();
    if (targetId == null || targetId.isEmpty) {
      throw const AiActionException('附件目标缺失。');
    }
    final existing = await attachments.get(id: targetId, bookId: bookId);
    if (existing == null) {
      throw const AiActionException(
        '附件已不存在，请重新生成计划。',
        stale: true,
      );
    }
    if (operation.before['file_name']?.toString() != existing.fileName ||
        operation.before['mime']?.toString() != existing.mime) {
      throw const AiActionException(
        '附件在预览后发生了变化，请重新生成计划。',
        stale: true,
      );
    }
    switch (operation.mutation) {
      case AiDataMutation.delete:
        await attachments.deleteForBook(id: existing.id, bookId: bookId);
        _pendingAttachmentByteDeletes.add(existing.relativePath);
      case AiDataMutation.update:
        final transactionId = _requiredDataString(
          operation.after,
          'transaction_id',
        );
        await attachments.relink(
          id: existing.id,
          bookId: bookId,
          transactionId: transactionId,
        );
      case AiDataMutation.create:
      case AiDataMutation.archive:
      case AiDataMutation.merge:
        throw const AiActionException('附件计划只支持删除或重新关联。');
    }
  }

  Future<void> _validateRecurringReferences(
    Map<String, Object?> after,
  ) async {
    final kind = _recurringKind(after);
    final accounts = await _ledger.listAccounts(bookId);
    final category = _findAccount(
      accounts,
      _requiredDataString(after, 'category_account_id'),
    );
    final account = _findAccount(
      accounts,
      _requiredDataString(after, 'account_id'),
    );
    if (category == null || category.type != kind) {
      throw const AiActionException(
        '周期记账分类已变化，请重新生成计划。',
        stale: true,
      );
    }
    if (account == null ||
        (account.type != 'asset' && account.type != 'liability')) {
      throw const AiActionException(
        '周期记账账户已变化，请重新生成计划。',
        stale: true,
      );
    }
  }

  Future<LocalRecurringRule> _requireRecurringRule(
    LocalRecurringRepository recurring,
    String? targetId,
  ) async {
    if (targetId == null || targetId.isEmpty) {
      throw const AiActionException('周期记账目标缺失。');
    }
    final existing = await recurring.get(id: targetId, bookId: bookId);
    if (existing == null) {
      throw const AiActionException(
        '周期记账规则已不存在，请重新生成计划。',
        stale: true,
      );
    }
    return existing;
  }

  void _validateRecurringSnapshot(
    LocalRecurringRule current,
    Map<String, Object?> before,
  ) {
    final amount = BigInt.tryParse(
      before['amount_minor']?.toString() ?? '',
    );
    if (current.name != before['name']?.toString() ||
        current.kind != before['kind']?.toString() ||
        current.amountMinor != amount ||
        current.categoryAccountId !=
            before['category_account_id']?.toString() ||
        current.accountId != before['account_id']?.toString() ||
        current.dayOfMonth !=
            int.tryParse(before['day_of_month']?.toString() ?? '') ||
        current.active != (_dataBool(before['active']) ?? current.active)) {
      throw const AiActionException(
        '周期记账规则已变化，请重新生成计划。',
        stale: true,
      );
    }
  }

  String _recurringKind(Map<String, Object?> data) {
    final kind = _requiredDataString(data, 'kind');
    if (kind != 'expense' && kind != 'income') {
      throw const AiActionException('周期记账只支持支出或收入。');
    }
    return kind;
  }

  int _requiredDataDay(Map<String, Object?> data) {
    final day = int.tryParse(data['day_of_month']?.toString() ?? '');
    if (day == null || day < 1 || day > 31) {
      throw const AiActionException('周期记账日期必须在 1 到 31 之间。');
    }
    return day;
  }

  List<String> _requiredStringList(
    Map<String, Object?> data,
    String key,
  ) {
    final raw = data[key];
    if (raw is! List) {
      throw AiActionException('数据修改计划缺少 $key。');
    }
    final values = [
      for (final item in raw)
        if (item?.toString().trim().isNotEmpty ?? false)
          item!.toString().trim(),
    ];
    if (values.isEmpty) {
      throw AiActionException('数据修改计划缺少 $key。');
    }
    return values;
  }

  MerchantRule? _findMerchantRule(List<MerchantRule> rules, String? id) {
    if (id == null || id.isEmpty) return null;
    for (final rule in rules) {
      if (rule.id == id) return rule;
    }
    return null;
  }

  void _validateMerchantRuleSnapshot(
    MerchantRule current,
    Map<String, Object?> before,
  ) {
    final needles = before['needles'];
    final expectedNeedles = needles is List
        ? [
            for (final item in needles)
              if (item?.toString().trim().isNotEmpty ?? false)
                item!.toString().trim(),
          ]
        : const <String>[];
    if (current.categoryKey != before['category_key']?.toString() ||
        !_sameStrings(current.needles, expectedNeedles)) {
      throw const AiActionException(
        '商户规则已变化，请重新生成计划。',
        stale: true,
      );
    }
  }

  bool _sameStrings(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index += 1) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  bool? _dataBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = value?.toString().trim().toLowerCase();
    return switch (text) {
      'true' || '1' || 'yes' => true,
      'false' || '0' || 'no' => false,
      _ => null,
    };
  }

  Future<void> _validateBudgetCategory(String categoryId) async {
    if (categoryId.isEmpty) return;
    final accounts = await _ledger.listAccounts(bookId);
    final category = _findAccount(accounts, categoryId);
    if (category == null || category.type != 'expense') {
      throw const AiActionException(
        '预算分类已不存在。',
        stale: true,
      );
    }
  }

  Future<LocalBudgetRecord> _requireBudget(String? targetId) async {
    final budgets = _budgets;
    if (budgets == null) {
      throw const AiActionException('预算存储尚未配置。');
    }
    if (targetId == null || targetId.isEmpty) {
      throw const AiActionException('预算目标缺失。');
    }
    final budget = await budgets.get(id: targetId, bookId: bookId);
    if (budget == null) {
      throw const AiActionException('预算已不存在。', stale: true);
    }
    return budget;
  }

  void _validateBudgetSnapshot(
    LocalBudgetRecord current,
    Map<String, Object?> before,
  ) {
    final name = before['name']?.toString();
    final amount = BigInt.tryParse(before['amount_minor']?.toString() ?? '');
    final category = before['category_account_id']?.toString() ?? '';
    if (current.name != name ||
        current.amountMinor != amount ||
        current.categoryAccountId != category) {
      throw const AiActionException(
        '预算已变化，请重新生成计划。',
        stale: true,
      );
    }
  }

  Account? _findAccount(List<Account> accounts, String? id) {
    if (id == null || id.isEmpty) return null;
    for (final account in accounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  void _validateCategorySnapshot(
    Account current,
    Map<String, Object?> before,
  ) {
    if (current.bookId != bookId ||
        (current.type != 'expense' && current.type != 'income') ||
        current.name != before['name']?.toString() ||
        current.type != before['type']?.toString() ||
        current.parentAccountId !=
            _dataStringOrNull(before['parent_account_id'])) {
      throw const AiActionException(
        '分类已变化，请重新生成计划。',
        stale: true,
      );
    }
  }

  void _validateBalanceAccountSnapshot(
    Account current,
    Map<String, Object?> before,
  ) {
    if (current.bookId != bookId ||
        (current.type != 'asset' && current.type != 'liability') ||
        current.name != before['name']?.toString() ||
        current.type != before['type']?.toString()) {
      throw const AiActionException(
        '账户已变化，请重新生成计划。',
        stale: true,
      );
    }
  }

  AiDataOperation _singleDataOperation(
    AiActionPlan plan,
    AiDataEntity entity,
  ) {
    if (plan.operations.isNotEmpty || plan.dataOperations.length != 1) {
      throw const AiActionException('数据修改计划结构无效。');
    }
    final operation = plan.dataOperations.single;
    if (operation.entity != entity) {
      throw const AiActionException('数据修改计划类型不匹配。');
    }
    return operation;
  }

  String _requiredDataString(Map<String, Object?> data, String key) {
    final value = data[key]?.toString().trim();
    if (value == null || value.isEmpty) {
      throw AiActionException('数据修改计划缺少 $key。');
    }
    return value;
  }

  BigInt _requiredDataMinor(Map<String, Object?> data, String key) {
    final value = BigInt.tryParse(data[key]?.toString() ?? '');
    if (value == null || value <= BigInt.zero) {
      throw AiActionException('数据修改计划缺少有效 $key。');
    }
    return value;
  }

  String? _dataStringOrNull(Object? value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  Future<void> _executeUpdates(AiActionPlan plan) async {
    final updates = <AiResolvedTransactionUpdate>[];
    final metadataUpdates = <AiResolvedTransactionUpdate>[];
    for (final operation in plan.operations) {
      final current = await _readAndValidateOperation(
        plan,
        operation,
        allowComplexEntries: true,
      );
      final next = operation.patch.apply(current);
      if (current.kind != next.kind) {
        throw const AiActionException('AI 修改暂不支持改变交易类型。');
      }
      if (next.amountMinor <= BigInt.zero) {
        throw const AiActionException('金额必须大于 0。');
      }
      final resolved =
          AiResolvedTransactionUpdate(current: current, next: next);
      final complex = !current.isAiEditable ||
          current.kind == TransactionSummaryKind.adjustment ||
          current.entryCount != 2;
      if (!complex) {
        updates.add(resolved);
        continue;
      }
      final patch = operation.patch;
      if (patch.amountMinor.isPresent ||
          patch.categoryAccountId.isPresent ||
          patch.accountId.isPresent ||
          patch.toAccountId.isPresent) {
        throw const AiActionException(
          '该交易包含拆分、退款或调整分录，只支持修改日期和备注。',
          stale: true,
        );
      }
      metadataUpdates.add(resolved);
    }
    if (updates.isNotEmpty) {
      await _app.updateTransactionsFromAi(updates);
    }
    for (final update in metadataUpdates) {
      await _app.updateTransactionMetadataFromAi(
        current: update.current,
        next: update.next,
      );
    }
  }

  Future<void> _executeDelete(AiActionPlan plan) async {
    final operation = plan.operations.single;
    final current = await _readAndValidateOperation(
      plan,
      operation,
      allowComplexEntries: true,
    );
    await _app.deleteTransactionFromAi(
      transactionId: current.id,
      baseVersion: current.version,
    );
  }

  Future<void> _executeRestoreTransaction(AiActionPlan plan) async {
    final operation = _singleDataOperation(plan, AiDataEntity.transaction);
    final targetId = operation.targetId?.trim();
    if (targetId == null || targetId.isEmpty) {
      throw const AiActionException('恢复交易缺少目标标识。');
    }
    final current = await _ledger.getEditableTransaction(
      bookId: bookId,
      transactionId: targetId,
      includeDeleted: true,
    );
    if (current == null || current.deletedAt == null) {
      throw const AiActionException(
        '交易没有被删除，或已经恢复。',
        stale: true,
      );
    }
    final before = AiTransactionSnapshot.tryParse(operation.before);
    if (before == null || !before.matches(current)) {
      throw const AiActionException(
        '交易在删除后发生了变化，请重新生成恢复计划。',
        stale: true,
      );
    }
    await _app.restoreTransactionFromAi(
      transactionId: current.id,
      baseVersion: current.version,
    );
  }

  Future<EditableTransaction> _readAndValidateOperation(
    AiActionPlan plan,
    AiTransactionOperation operation, {
    bool allowComplexEntries = false,
  }) async {
    final current = await _ledger.getEditableTransaction(
      bookId: bookId,
      transactionId: operation.transactionId,
    );
    if (current == null || current.deletedAt != null) {
      throw const AiActionException('交易已经不存在。', stale: true);
    }
    if (!allowComplexEntries &&
        (!current.isAiEditable ||
            current.kind == TransactionSummaryKind.adjustment ||
            current.entryCount != 2)) {
      throw const AiActionException(
        '该交易包含拆分分录，暂不支持 AI 修改。',
        stale: true,
      );
    }
    if (current.bookId != plan.bookId || current.bookId != bookId) {
      throw const AiActionException('交易不属于当前账本。', stale: true);
    }
    if (current.version != operation.baseVersion ||
        !operation.before.matches(current)) {
      throw const AiActionException(
        '交易在预览后发生了变化，请重新生成修改计划。',
        stale: true,
      );
    }
    return current;
  }

  String _statusMessage(AiActionPlanStatus status) {
    return switch (status) {
      AiActionPlanStatus.expired => '修改预览已过期，请重新生成。',
      AiActionPlanStatus.cancelled => '修改计划已取消。',
      AiActionPlanStatus.stale => '数据已变化，请重新生成。',
      AiActionPlanStatus.failed => '修改计划执行失败，请重新生成。',
      AiActionPlanStatus.executing => '修改计划正在执行。',
      AiActionPlanStatus.applied => '修改计划已经执行。',
      AiActionPlanStatus.prepared ||
      AiActionPlanStatus.awaitingConfirmation =>
        '修改计划当前不可执行。',
    };
  }
}
