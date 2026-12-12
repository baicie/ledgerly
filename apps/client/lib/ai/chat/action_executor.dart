import '../../application/ledger_app_service.dart';
import '../../application/merchant_classifier.dart';
import '../../application/merchant_rule_store.dart';
import '../../data/database.dart';
import '../../data/ledger_repository.dart';
import '../../data/local_attachment_repository.dart';
import '../../data/local_budget_repository.dart';
import '../../data/local_recurring_repository.dart';
import 'action_plan.dart';
import 'action_plan_store.dart';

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
  final bool localBudgetWritesEnabled;
  final String bookId;
  final DateTime Function() _clock;
  final List<String> _pendingAttachmentByteDeletes = [];

  Future<void> confirm(String planId) async {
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
            await _executeCategory(plan);
          case AiActionType.createAccount:
          case AiActionType.updateAccount:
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
    } on StaleTransactionException catch (error) {
      await _plans.markStale(
        plan.id,
        bookId: bookId,
        executionId: executionId,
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
      rethrow;
    } catch (_) {
      const message = '执行修改失败，请检查计划后重试。';
      await _plans.markFailed(
        plan.id,
        bookId: bookId,
        message: message,
        executionId: executionId,
      );
      throw const AiActionException(message);
    }
    _pendingAttachmentByteDeletes.clear();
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

  Future<int> recoverInterrupted() {
    return _plans.recoverInterruptedExecutions(bookId: bookId);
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
        throw const AiActionException('暂不支持通过 AI 删除分类。');
    }
  }

  Future<void> _executeAccount(AiActionPlan plan) async {
    final operation = _singleDataOperation(plan, AiDataEntity.account);
    final accounts = await _ledger.listAccounts(bookId);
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
        throw const AiActionException('暂不支持通过 AI 删除账户。');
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
    }
  }

  Future<void> _executeAttachment(AiActionPlan plan) async {
    final attachments = _attachments;
    if (attachments == null) {
      throw const AiActionException('附件存储尚未配置。');
    }
    final operation = _singleDataOperation(plan, AiDataEntity.attachment);
    if (operation.mutation != AiDataMutation.delete) {
      throw const AiActionException('附件计划只支持删除。');
    }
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
    await attachments.deleteForBook(id: existing.id, bookId: bookId);
    _pendingAttachmentByteDeletes.add(existing.relativePath);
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
