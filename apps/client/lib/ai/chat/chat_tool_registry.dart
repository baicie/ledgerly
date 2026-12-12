import '../../data/database.dart' show Account;
import '../../data/ledger_repository.dart';
import '../../data/local_budget_repository.dart';
import '../../data/local_recurring_repository.dart';
import '../../domain/default_categories.dart';
import 'package:uuid/uuid.dart';
import 'action_plan.dart';
import 'action_plan_store.dart';
import 'chat_models.dart';

class ChatToolExecution {
  const ChatToolExecution({
    required this.observation,
    this.sources = const [],
    this.draft,
    this.action,
    this.actionPlan,
    this.ambiguousCandidates = const [],
  });

  final ChatToolObservation observation;
  final List<ChatSource> sources;
  final AiTransactionDraft? draft;
  final ChatAction? action;
  final AiActionPlan? actionPlan;
  final List<ChatTransactionRef> ambiguousCandidates;
}

class ChatToolException implements Exception {
  const ChatToolException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ChatToolRegistry {
  ChatToolRegistry({
    required LedgerRepository ledgerRepository,
    required LocalBudgetRepository budgetRepository,
    required LocalRecurringRepository recurringRepository,
    required this.bookId,
    this.planStore,
    this.budgetWritesEnabled = true,
    DateTime Function()? clock,
  })  : _ledger = ledgerRepository,
        _budgets = budgetRepository,
        _recurring = recurringRepository,
        _clock = clock ?? DateTime.now;

  final LedgerRepository _ledger;
  final LocalBudgetRepository _budgets;
  final LocalRecurringRepository _recurring;
  final String bookId;
  final AiActionPlanStore? planStore;
  final bool budgetWritesEnabled;
  final DateTime Function() _clock;
  final Map<String, _CandidateCacheEntry> _candidateCache = {};

  static const supportedTools = {
    'get_period_summary',
    'list_transactions',
    'get_budget_status',
    'get_account_balance',
    'list_recurring_rules',
    'list_categories',
    'draft_transaction',
    'open_transactions',
    'prepare_transaction_create',
    'prepare_transaction_update',
    'prepare_transaction_delete',
    'prepare_budget_create',
    'prepare_budget_update',
    'prepare_budget_delete',
    'prepare_category_create',
    'prepare_category_update',
    'prepare_account_create',
    'prepare_account_update',
  };

  void authorizeCandidate(
    String reference, {
    required String conversationId,
    required String tool,
  }) {
    _purgeCandidateCache();
    final entry = _candidateCache[reference];
    if (entry == null || entry.conversationId != conversationId) {
      throw const ChatToolException('候选交易已失效，请重新查询。');
    }
    if (entry.tool != tool) {
      throw const ChatToolException('候选交易与当前操作不匹配，请重新查询。');
    }
    entry.userSelected = true;
  }

  Future<ChatToolExecution> execute(
    String tool,
    Map<String, dynamic> arguments, {
    String? conversationId,
    String? turnId,
  }) async {
    if (!supportedTools.contains(tool)) {
      throw ChatToolException('不支持的工具：$tool');
    }
    await _ledger.seedIfEmpty();
    switch (tool) {
      case 'get_period_summary':
        return _periodSummary(arguments);
      case 'list_transactions':
        return _listTransactions(arguments);
      case 'get_budget_status':
        return _budgetStatus(arguments);
      case 'get_account_balance':
        return _accountBalances(arguments);
      case 'list_recurring_rules':
        return _recurringRules(arguments);
      case 'list_categories':
        return _categories(arguments);
      case 'draft_transaction':
        return _draftTransaction(arguments);
      case 'open_transactions':
        return _openTransactions(arguments);
      case 'prepare_transaction_create':
        return _prepareTransactionCreate(arguments, conversationId, turnId);
      case 'prepare_transaction_update':
        return _prepareTransactionUpdate(arguments, conversationId);
      case 'prepare_transaction_delete':
        return _prepareTransactionDelete(arguments, conversationId);
      case 'prepare_budget_create':
        return _prepareBudgetCreate(arguments, conversationId, turnId);
      case 'prepare_budget_update':
        return _prepareBudgetUpdate(arguments, conversationId, turnId);
      case 'prepare_budget_delete':
        return _prepareBudgetDelete(arguments, conversationId, turnId);
      case 'prepare_category_create':
        return _prepareCategoryCreate(arguments, conversationId, turnId);
      case 'prepare_category_update':
        return _prepareCategoryUpdate(arguments, conversationId, turnId);
      case 'prepare_account_create':
        return _prepareAccountCreate(arguments, conversationId, turnId);
      case 'prepare_account_update':
        return _prepareAccountUpdate(arguments, conversationId, turnId);
    }
    throw ChatToolException('不支持的工具：$tool');
  }

  Future<ChatToolExecution> _periodSummary(
    Map<String, dynamic> arguments,
  ) async {
    final range = _range(arguments);
    final accounts = await _ledger.listAccounts(bookId);
    final categoryQuery = _stringArg(arguments['category']);
    var transactions = await _ledger.watchSummariesSync(
      bookId,
      monthStart: range.startUtc,
      monthEnd: range.endExclusiveUtc,
    );
    if (categoryQuery != null) {
      transactions = [
        for (final transaction in transactions)
          if (_matchesCategoryQuery(transaction, categoryQuery, accounts))
            transaction,
      ];
    }

    var income = BigInt.zero;
    var expense = BigInt.zero;
    var incomeCount = 0;
    var expenseCount = 0;
    final expenseByCategory = <String, _AmountBucket>{};
    final incomeByCategory = <String, _AmountBucket>{};
    final monthlyFlow = <String, _MonthlyFlow>{};
    for (final transaction in transactions) {
      final label = _categoryLabel(transaction.categoryName);
      final local = transaction.occurredAt.toLocal();
      final monthKey =
          '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}';
      switch (transaction.kind) {
        case TransactionSummaryKind.income:
          income += transaction.amountMinor;
          incomeCount += 1;
          final flow = monthlyFlow.putIfAbsent(monthKey, _MonthlyFlow.new);
          flow.income += transaction.amountMinor;
          incomeByCategory
              .putIfAbsent(label, _AmountBucket.new)
              .add(transaction.amountMinor);
        case TransactionSummaryKind.expense:
          expense += transaction.amountMinor;
          expenseCount += 1;
          final flow = monthlyFlow.putIfAbsent(monthKey, _MonthlyFlow.new);
          flow.expense += transaction.amountMinor;
          expenseByCategory
              .putIfAbsent(label, _AmountBucket.new)
              .add(transaction.amountMinor);
        case TransactionSummaryKind.transfer:
        case TransactionSummaryKind.adjustment:
          break;
      }
    }
    final balance = income - expense;
    Map<String, _AmountBucket>? previousExpense;
    if (_boolArg(arguments['comparePrevious'])) {
      final dayCount = DateTime.utc(
            range.to.year,
            range.to.month,
            range.to.day,
          )
              .difference(
                DateTime.utc(
                  range.from.year,
                  range.from.month,
                  range.from.day,
                ),
              )
              .inDays +
          1;
      final previousEnd = DateTime(
        range.from.year,
        range.from.month,
        range.from.day - 1,
      );
      final previousStart = DateTime(
        previousEnd.year,
        previousEnd.month,
        previousEnd.day - dayCount + 1,
      );
      var previousTransactions = await _ledger.watchSummariesSync(
        bookId,
        monthStart: previousStart.toUtc(),
        monthEnd:
            DateTime(previousEnd.year, previousEnd.month, previousEnd.day + 1)
                .toUtc(),
      );
      if (categoryQuery != null) {
        previousTransactions = [
          for (final transaction in previousTransactions)
            if (_matchesCategoryQuery(transaction, categoryQuery, accounts))
              transaction,
        ];
      }
      previousExpense = <String, _AmountBucket>{};
      for (final transaction in previousTransactions) {
        if (transaction.kind != TransactionSummaryKind.expense) continue;
        previousExpense
            .putIfAbsent(
              _categoryLabel(transaction.categoryName),
              _AmountBucket.new,
            )
            .add(transaction.amountMinor);
      }
    }
    final conditions = {
      'from': _dateOnly(range.from),
      'to': _dateOnly(range.to),
      if (categoryQuery != null) 'category': categoryQuery,
    };
    final source = ChatSource(
      tool: 'get_period_summary',
      title: '${_dateOnly(range.from)} 至 ${_dateOnly(range.to)} 汇总',
      conditions: conditions,
      facts: [
        ChatFact(label: '收入', value: formatChatAmount(income)),
        ChatFact(label: '支出', value: formatChatAmount(expense)),
        ChatFact(label: '结余', value: formatChatAmount(balance)),
        ChatFact(label: '流水', value: '${incomeCount + expenseCount} 笔'),
      ],
    );
    final result = <String, Object?>{
      'period': {'from': _dateOnly(range.from), 'to': _dateOnly(range.to)},
      'currency': 'CNY',
      'category_filter': categoryQuery,
      'totals': {
        'income': formatChatAmount(income),
        'expense': formatChatAmount(expense),
        'balance': formatChatAmount(balance),
        'income_count': incomeCount,
        'expense_count': expenseCount,
      },
      'expense_by_category': _encodeBuckets(expenseByCategory),
      'income_by_category': _encodeBuckets(incomeByCategory),
      'by_month': _encodeMonthlyFlow(monthlyFlow),
      if (previousExpense != null)
        'expense_category_changes': _encodeCategoryChanges(
          current: expenseByCategory,
          previous: previousExpense,
        ),
    };
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'get_period_summary',
        arguments: arguments,
        result: result,
      ),
      sources: [source],
    );
  }

  Future<ChatToolExecution> _listTransactions(
    Map<String, dynamic> arguments,
  ) async {
    final allTime = _boolArg(arguments['allTime']);
    final range = allTime ? null : _range(arguments);
    final accounts = await _ledger.listAccounts(bookId);
    final categoryQuery = _stringArg(arguments['category']);
    final keyword = _stringArg(arguments['keyword'])?.toLowerCase();
    final kind = _parseKind(arguments['kind']);
    final minimum = _parseOptionalYuanMinor(arguments['minAmountYuan']);
    final maximum = _parseOptionalYuanMinor(arguments['maxAmountYuan']);
    final limit = _parseLimit(arguments['limit']);

    var transactions = range == null
        ? await _ledger.watchSummariesSync(bookId)
        : await _ledger.watchSummariesSync(
            bookId,
            monthStart: range.startUtc,
            monthEnd: range.endExclusiveUtc,
          );
    transactions = [
      for (final transaction in transactions)
        if ((categoryQuery == null ||
                _matchesCategoryQuery(transaction, categoryQuery, accounts)) &&
            (keyword == null || _matchesKeyword(transaction, keyword)) &&
            (kind == null || transaction.kind == kind) &&
            (minimum == null || transaction.amountMinor >= minimum) &&
            (maximum == null || transaction.amountMinor <= maximum))
          transaction,
    ];
    transactions.sort(
      (left, right) => right.occurredAt.compareTo(left.occurredAt),
    );
    final totalCount = transactions.length;
    final selected = transactions.take(limit).toList();
    final total = selected.fold<BigInt>(
      BigInt.zero,
      (sum, transaction) =>
          transaction.kind == TransactionSummaryKind.expense ||
                  transaction.kind == TransactionSummaryKind.income
              ? sum + transaction.amountMinor
              : sum,
    );
    final conditions = {
      if (range != null) 'from': _dateOnly(range.from),
      if (range != null) 'to': _dateOnly(range.to),
      if (allTime) 'period': 'all_time',
      if (categoryQuery != null) 'category': categoryQuery,
      if (keyword != null) 'keyword': keyword,
      if (kind != null) 'kind': kind.name,
      if (minimum != null) 'min': formatChatAmount(minimum),
      if (maximum != null) 'max': formatChatAmount(maximum),
    };
    final publicTransactions = [
      for (final transaction in selected) _publicTransaction(transaction),
    ];
    final source = ChatSource(
      tool: 'list_transactions',
      title: '流水查询',
      conditions: conditions,
      facts: [
        ChatFact(label: '匹配', value: '$totalCount 笔'),
        ChatFact(label: '已列出', value: '${selected.length} 笔'),
        if (selected.isNotEmpty)
          ChatFact(label: '合计', value: formatChatAmount(total)),
      ],
      transactions: [
        for (final transaction in selected) _transactionRef(transaction),
      ],
    );
    final result = <String, Object?>{
      'period': range == null
          ? {'all_time': true}
          : {'from': _dateOnly(range.from), 'to': _dateOnly(range.to)},
      'currency': 'CNY',
      'matched_count': totalCount,
      'listed_count': selected.length,
      'truncated': selected.length < totalCount,
      'total': formatChatAmount(total),
      'transactions': publicTransactions,
    };
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'list_transactions',
        arguments: arguments,
        result: result,
      ),
      sources: [source],
    );
  }

  Future<ChatToolExecution> _budgetStatus(
    Map<String, dynamic> arguments,
  ) async {
    if (!budgetWritesEnabled) {
      throw const ChatToolException(
        '当前使用远端预算，AI 暂不能读取或修改远端预算。',
      );
    }
    final month = _monthRange(arguments['month']);
    final budgets = await _budgets.list(bookId);
    final transactions = await _ledger.watchSummariesSync(
      bookId,
      monthStart: month.startUtc,
      monthEnd: month.endExclusiveUtc,
    );
    final categories = await _ledger.listCategories(bookId, 'expense');
    final parentById = {
      for (final category in categories) category.id: category.parentAccountId,
    };
    final rows = <Map<String, Object?>>[];
    var totalBudget = BigInt.zero;
    var totalSpent = BigInt.zero;
    var overCount = 0;
    for (final budget in budgets) {
      final spent = spentForBudget(
        budget: budget,
        transactions: transactions,
        parentById: parentById,
      );
      totalBudget += budget.amountMinor;
      totalSpent += spent;
      final over = spent > budget.amountMinor;
      if (over) overCount += 1;
      rows.add({
        'name': budget.name,
        'category': _budgetCategoryLabel(
          budget.categoryAccountId,
          categories,
        ),
        'limit': formatChatAmount(budget.amountMinor),
        'spent': formatChatAmount(spent),
        'remaining': formatChatAmount(budget.amountMinor - spent),
        'over_budget': over,
      });
    }
    final monthLabel = '${month.from.year.toString().padLeft(4, '0')}-'
        '${month.from.month.toString().padLeft(2, '0')}';
    final source = ChatSource(
      tool: 'get_budget_status',
      title: '$monthLabel 预算进度',
      conditions: {'month': monthLabel},
      facts: [
        ChatFact(label: '预算', value: formatChatAmount(totalBudget)),
        ChatFact(label: '已用', value: formatChatAmount(totalSpent)),
        ChatFact(label: '超支', value: '$overCount 项'),
      ],
    );
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'get_budget_status',
        arguments: arguments,
        result: {
          'month': monthLabel,
          'currency': 'CNY',
          'budget_count': budgets.length,
          'over_budget_count': overCount,
          'total_limit': formatChatAmount(totalBudget),
          'total_spent': formatChatAmount(totalSpent),
          'budgets': rows,
        },
      ),
      sources: [source],
    );
  }

  Future<ChatToolExecution> _accountBalances(
    Map<String, dynamic> arguments,
  ) async {
    final accounts = await _ledger.listAccounts(bookId);
    final rows = <Map<String, Object?>>[];
    var assetTotal = BigInt.zero;
    var liabilityTotal = BigInt.zero;
    for (final account in accounts) {
      if (account.type != 'asset' && account.type != 'liability') continue;
      final balance = await _ledger.accountBalance(account.id);
      if (account.type == 'asset') {
        assetTotal += balance;
      } else {
        liabilityTotal += balance;
      }
      rows.add({
        'name': _accountLabel(account),
        'type': account.type,
        'balance': formatChatAmount(balance),
      });
    }
    final source = ChatSource(
      tool: 'get_account_balance',
      title: '账户余额',
      facts: [
        ChatFact(label: '资产', value: formatChatAmount(assetTotal)),
        ChatFact(label: '负债', value: formatChatAmount(liabilityTotal)),
      ],
    );
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'get_account_balance',
        arguments: arguments,
        result: {
          'currency': 'CNY',
          'asset_total': formatChatAmount(assetTotal),
          'liability_total': formatChatAmount(liabilityTotal),
          'accounts': rows,
        },
      ),
      sources: [source],
    );
  }

  Future<ChatToolExecution> _recurringRules(
    Map<String, dynamic> arguments,
  ) async {
    final rules = await _recurring.list(bookId);
    final accounts = await _ledger.listAccounts(bookId);
    final accountsById = {for (final account in accounts) account.id: account};
    final rows = <Map<String, Object?>>[];
    for (final rule in rules) {
      rows.add({
        'name': rule.name,
        'kind': rule.kind,
        'amount': formatChatAmount(rule.amountMinor),
        'category': _categoryLabel(accountsById[rule.categoryAccountId]?.name),
        'account': _accountLabel(accountsById[rule.accountId]),
        'day_of_month': rule.dayOfMonth,
        'next_run_date': rule.nextRunDate,
        'active': rule.active,
      });
    }
    final activeCount = rules.where((rule) => rule.active).length;
    final source = ChatSource(
      tool: 'list_recurring_rules',
      title: '周期记账',
      facts: [
        ChatFact(label: '规则', value: '${rules.length} 项'),
        ChatFact(label: '启用', value: '$activeCount 项'),
      ],
    );
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'list_recurring_rules',
        arguments: arguments,
        result: {
          'rule_count': rules.length,
          'active_count': activeCount,
          'rules': rows,
        },
      ),
      sources: [source],
    );
  }

  Future<ChatToolExecution> _categories(
    Map<String, dynamic> arguments,
  ) async {
    final rawType = _stringArg(arguments['type']);
    final type = switch (rawType) {
      null => null,
      'expense' || '支出' => 'expense',
      'income' || '收入' => 'income',
      _ => throw ChatToolException('不支持的分类类型：$rawType'),
    };
    final accounts = await _ledger.listAccounts(bookId);
    final byId = {for (final account in accounts) account.id: account};
    final rows = <Map<String, Object?>>[];
    for (final account in accounts) {
      if (account.type != 'expense' && account.type != 'income') continue;
      if (type != null && account.type != type) continue;
      final parent = byId[account.parentAccountId];
      rows.add({
        'name': _categoryLabel(account.name),
        'type': account.type,
        if (parent != null) 'parent': _categoryLabel(parent.name),
        'level': parent == null ? 1 : 2,
      });
    }
    rows.sort((left, right) {
      final typeCompare =
          left['type'].toString().compareTo(right['type'].toString());
      if (typeCompare != 0) return typeCompare;
      final parentCompare = (left['parent'] ?? '').toString().compareTo(
            (right['parent'] ?? '').toString(),
          );
      if (parentCompare != 0) return parentCompare;
      return left['name'].toString().compareTo(right['name'].toString());
    });
    final expenseCount = rows.where((row) => row['type'] == 'expense').length;
    final incomeCount = rows.where((row) => row['type'] == 'income').length;
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'list_categories',
        arguments: arguments,
        result: {
          'count': rows.length,
          'expense_count': expenseCount,
          'income_count': incomeCount,
          'categories': rows,
        },
      ),
      sources: [
        ChatSource(
          tool: 'list_categories',
          title: '分类列表',
          facts: [
            ChatFact(label: '支出分类', value: '$expenseCount 项'),
            ChatFact(label: '收入分类', value: '$incomeCount 项'),
          ],
        ),
      ],
    );
  }

  Future<ChatToolExecution> _draftTransaction(
    Map<String, dynamic> arguments,
  ) async {
    final occurredAt = _optionalDate(arguments['occurredAt']) ??
        DateTime(_clock().year, _clock().month, _clock().day);
    final amountText = _stringArg(arguments['amount']);
    if (amountText == null) {
      throw const ChatToolException('草稿缺少金额。');
    }
    final amount = _parseRequiredYuanMinor(amountText);
    if (amount <= BigInt.zero) {
      throw const ChatToolException('金额必须大于 0。');
    }
    final kind = AiDraftKind.fromStorage(
      _stringArg(arguments['kind'])?.toLowerCase(),
    );
    final description = _stringArg(arguments['description']) ?? 'AI 记账草稿';
    final categoryName = _stringArg(arguments['categoryName']);
    final accountName = _stringArg(arguments['accountName']);
    final accounts = await _ledger.listAccounts(bookId);
    final categoryType = kind == AiDraftKind.income ? 'income' : 'expense';
    Account? matchedCategory;
    Account? matchedAccount;
    String? categoryAmbiguity;
    String? accountAmbiguity;
    if (categoryName != null) {
      try {
        matchedCategory = _matchUniqueAccount(
          accounts.where((account) => account.type == categoryType),
          categoryName,
          category: true,
        );
      } on ChatToolException {
        categoryAmbiguity = '「$categoryName」匹配到多个分类，请确认时手动选择。';
      }
    }
    if (accountName != null) {
      try {
        matchedAccount = _matchUniqueAccount(
          accounts.where(
            (account) => account.type == 'asset' || account.type == 'liability',
          ),
          accountName,
        );
      } on ChatToolException {
        accountAmbiguity = '「$accountName」匹配到多个账户，请确认时手动选择。';
      }
    }
    final warnings = <String>[
      if (categoryName == null)
        '未识别分类，请确认时选择分类。'
      else if (categoryAmbiguity != null)
        categoryAmbiguity
      else if (matchedCategory == null)
        '没有找到分类「$categoryName」，请确认时选择。',
      if (accountName == null)
        '未识别账户，请确认时选择账户。'
      else if (accountAmbiguity != null)
        accountAmbiguity
      else if (matchedAccount == null)
        '没有找到账户「$accountName」，请确认时选择。',
    ];
    final draft = AiTransactionDraft(
      kind: kind,
      occurredAt: occurredAt,
      amountMinor: amount,
      description: description,
      categoryId: matchedCategory?.id,
      categoryName: categoryName ?? _categoryLabel(matchedCategory?.name),
      accountId: matchedAccount?.id,
      accountName: accountName ?? _accountLabel(matchedAccount),
      warnings: warnings,
    );
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'draft_transaction',
        arguments: arguments,
        result: {...draft.toPublicJson(), 'message': '已生成待确认草稿，尚未写入账本。'},
      ),
      draft: draft,
    );
  }

  Future<ChatToolExecution> _prepareTransactionCreate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final kind =
        _parseKind(arguments['kind']) ?? TransactionSummaryKind.expense;
    if (kind == TransactionSummaryKind.adjustment) {
      throw const ChatToolException('不能新建调整交易。');
    }
    final amountText =
        _stringArg(arguments['amountYuan']) ?? _stringArg(arguments['amount']);
    if (amountText == null) {
      throw const ChatToolException('新建交易缺少金额。');
    }
    final amountMinor = _parseRequiredYuanMinor(amountText);
    if (amountMinor <= BigInt.zero) {
      throw const ChatToolException('金额必须大于 0。');
    }
    final occurredAt = _optionalDate(arguments['occurredAt']) ??
        DateTime(_clock().year, _clock().month, _clock().day);
    final description = _truncate(
      _stringArg(arguments['description']) ?? 'AI 记账',
      120,
    );
    final accounts = await _ledger.listAccounts(bookId);
    final balanceAccounts = accounts.where(
      (account) => account.type == 'asset' || account.type == 'liability',
    );

    final after = <String, Object?>{
      'kind': kind.name,
      'occurred_at': _dateOnly(occurredAt),
      'amount_minor': amountMinor.toString(),
      'description': description,
    };
    late final String summary;
    if (kind == TransactionSummaryKind.transfer) {
      final fromName = _stringArg(arguments['fromAccountName']) ??
          _stringArg(arguments['accountName']);
      final toName = _stringArg(arguments['toAccountName']);
      if (fromName == null || toName == null) {
        throw const ChatToolException('转账需要转出账户和转入账户。');
      }
      final from = _matchUniqueAccount(balanceAccounts, fromName);
      final to = _matchUniqueAccount(balanceAccounts, toName);
      if (from == null) {
        throw ChatToolException('没有找到转出账户「$fromName」。');
      }
      if (to == null) {
        throw ChatToolException('没有找到转入账户「$toName」。');
      }
      if (from.id == to.id) {
        throw const ChatToolException('转出账户和转入账户不能相同。');
      }
      after
        ..['account_id'] = from.id
        ..['account_name'] = _accountLabel(from)
        ..['to_account_id'] = to.id
        ..['to_account_name'] = _accountLabel(to);
      summary = '新建 ${_dateOnly(occurredAt)} 转账 '
          '¥${formatChatAmount(amountMinor)}：'
          '${_accountLabel(from)} → ${_accountLabel(to)}';
    } else {
      final categoryName = _stringArg(arguments['categoryName']);
      final accountName = _stringArg(arguments['accountName']);
      if (categoryName == null || accountName == null) {
        throw const ChatToolException('新建支出或收入需要分类和账户。');
      }
      final category = _matchUniqueAccount(
        accounts.where((account) => account.type == kind.name),
        categoryName,
        category: true,
      );
      final account = _matchUniqueAccount(balanceAccounts, accountName);
      if (category == null) {
        throw ChatToolException('没有找到分类「$categoryName」。');
      }
      if (account == null) {
        throw ChatToolException('没有找到账户「$accountName」。');
      }
      after
        ..['category_account_id'] = category.id
        ..['category_name'] = _categoryLabel(category.name)
        ..['account_id'] = account.id
        ..['account_name'] = _accountLabel(account);
      final kindLabel = kind == TransactionSummaryKind.income ? '收入' : '支出';
      summary = '新建 ${_dateOnly(occurredAt)} $kindLabel '
          '¥${formatChatAmount(amountMinor)}：'
          '${_categoryLabel(category.name)} · ${_accountLabel(account)}';
    }

    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.createTransaction,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.transaction,
          mutation: AiDataMutation.create,
          summary: summary,
          after: after,
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_transaction_create',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareBudgetCreate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    _requireBudgetWrites();
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final accounts = await _ledger.listAccounts(bookId);
    final category = await _resolveBudgetCategory(
      arguments,
      accounts,
    );
    final amountText =
        _stringArg(arguments['amountYuan']) ?? _stringArg(arguments['amount']);
    if (amountText == null) {
      throw const ChatToolException('预算缺少金额。');
    }
    final amountMinor = _parseRequiredYuanMinor(amountText);
    if (amountMinor <= BigInt.zero) {
      throw const ChatToolException('预算金额必须大于 0。');
    }
    final budgets = await _budgets.list(bookId);
    if (budgets.any(
      (budget) => budget.categoryAccountId == category.id,
    )) {
      throw const ChatToolException(
        '该分类已有预算，请使用修改预算工具。',
      );
    }
    final name = _budgetNameArg(
      arguments['name'],
      fallback: category.id.isEmpty ? '总预算' : '${category.name}预算',
    );
    final targetId = _ledger.newId();
    final summary = category.id.isEmpty
        ? '新增总预算「$name」¥${formatChatAmount(amountMinor)}'
        : '新增「$name」：${category.name} '
            '¥${formatChatAmount(amountMinor)}';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.createBudget,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.budget,
          mutation: AiDataMutation.create,
          targetId: targetId,
          summary: summary,
          after: {
            'name': name,
            'amount_minor': amountMinor.toString(),
            'category_account_id': category.id,
            'category_name': category.name,
          },
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_budget_create',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareBudgetUpdate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    _requireBudgetWrites();
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final selector = _mapArg(arguments['selector'], 'selector');
    final rawPatch = _mapArg(arguments['patch'], 'patch');
    const allowed = {
      'name',
      'amountYuan',
      'deltaYuan',
      'increaseByYuan',
      'categoryName',
      'allExpenses',
    };
    final unknown =
        rawPatch.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) {
      throw ChatToolException('不支持的预算修改字段：${unknown.join('、')}');
    }
    if (rawPatch.isEmpty) {
      throw const ChatToolException('预算修改没有可执行字段。');
    }
    if (rawPatch.containsKey('amountYuan') &&
        (rawPatch.containsKey('deltaYuan') ||
            rawPatch.containsKey('increaseByYuan'))) {
      throw const ChatToolException('预算额度只能使用绝对值或增量之一。');
    }
    final accounts = await _ledger.listAccounts(bookId);
    final target = await _findBudgetTarget(selector, accounts);
    final before = {
      'name': target.name,
      'amount_minor': target.amountMinor.toString(),
      'category_account_id': target.categoryAccountId,
      'category_name': _budgetCategoryLabel(
        target.categoryAccountId,
        accounts,
      ),
    };
    var name = target.name;
    var amountMinor = target.amountMinor;
    var categoryId = target.categoryAccountId;
    if (rawPatch.containsKey('name')) {
      name = _budgetNameArg(rawPatch['name'], fallback: target.name);
    }
    if (rawPatch.containsKey('amountYuan')) {
      final text = _stringArg(rawPatch['amountYuan']);
      if (text == null) {
        throw const ChatToolException('预算金额不能为空。');
      }
      amountMinor = _parseRequiredYuanMinor(text);
      if (amountMinor <= BigInt.zero) {
        throw const ChatToolException('预算金额必须大于 0。');
      }
    }
    if (rawPatch.containsKey('deltaYuan') ||
        rawPatch.containsKey('increaseByYuan')) {
      final rawDelta = rawPatch['deltaYuan'] ?? rawPatch['increaseByYuan'];
      final deltaText = _stringArg(rawDelta);
      if (deltaText == null) {
        throw const ChatToolException('预算增量不能为空。');
      }
      final delta = _parseRequiredYuanMinor(deltaText);
      if (delta <= BigInt.zero) {
        throw const ChatToolException('预算增量必须大于 0。');
      }
      amountMinor = target.amountMinor + delta;
    }
    if (rawPatch.containsKey('categoryName') ||
        rawPatch.containsKey('allExpenses')) {
      final category = await _resolveBudgetCategory(rawPatch, accounts);
      categoryId = category.id;
      final duplicate = (await _budgets.list(bookId)).any(
        (budget) =>
            budget.id != target.id && budget.categoryAccountId == categoryId,
      );
      if (duplicate) {
        throw const ChatToolException('目标分类已有另一项预算。');
      }
    }
    if (name == target.name &&
        amountMinor == target.amountMinor &&
        categoryId == target.categoryAccountId) {
      throw const ChatToolException('预算修改内容与当前一致。');
    }
    final categoryLabel = _budgetCategoryLabel(categoryId, accounts);
    final summary =
        '修改预算「${target.name}」：$name · ¥${formatChatAmount(amountMinor)}'
        ' · $categoryLabel';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.updateBudget,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.budget,
          mutation: AiDataMutation.update,
          targetId: target.id,
          summary: summary,
          before: before,
          after: {
            'name': name,
            'amount_minor': amountMinor.toString(),
            'category_account_id': categoryId,
            'category_name': categoryLabel,
          },
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_budget_update',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareBudgetDelete(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    _requireBudgetWrites();
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final selector = _mapArg(arguments['selector'], 'selector');
    final accounts = await _ledger.listAccounts(bookId);
    final target = await _findBudgetTarget(selector, accounts);
    final summary =
        '删除预算「${target.name}」¥${formatChatAmount(target.amountMinor)}';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.deleteBudget,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.budget,
          mutation: AiDataMutation.delete,
          targetId: target.id,
          summary: summary,
          before: {
            'name': target.name,
            'amount_minor': target.amountMinor.toString(),
            'category_account_id': target.categoryAccountId,
            'category_name': _budgetCategoryLabel(
              target.categoryAccountId,
              accounts,
            ),
          },
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_budget_delete',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareCategoryCreate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final type = _categoryType(arguments['type']);
    final name = _categoryNameArg(arguments['name']);
    final accounts = await _ledger.listAccounts(bookId);
    if (accounts.any(
      (account) =>
          account.type == type &&
          defaultCategoryComparisonKey(account.name) ==
              defaultCategoryComparisonKey(name),
    )) {
      throw ChatToolException('分类「$name」已存在。');
    }
    final parentName = _stringArg(arguments['parentCategoryName']);
    final parent = parentName == null
        ? null
        : _matchUniqueAccount(
            accounts.where(
              (account) =>
                  account.type == type && account.parentAccountId == null,
            ),
            parentName,
            category: true,
          );
    if (parentName != null && parent == null) {
      throw ChatToolException('没有找到一级分类「$parentName」。');
    }
    final summary = parent == null
        ? '新增一级分类「$name」'
        : '在「${_categoryLabel(parent.name)}」下新增「$name」';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.createCategory,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.category,
          mutation: AiDataMutation.create,
          summary: summary,
          after: {
            'name': name,
            'type': type,
            if (parent != null) ...{
              'parent_account_id': parent.id,
              'parent_name': _categoryLabel(parent.name),
            },
          },
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_category_create',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareCategoryUpdate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final selector = _mapArg(arguments['selector'], 'selector');
    final rawPatch = _mapArg(arguments['patch'], 'patch');
    const allowed = {'name', 'parentCategoryName', 'makeRoot'};
    final unknown =
        rawPatch.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) {
      throw ChatToolException('不支持的分类修改字段：${unknown.join('、')}');
    }
    if (rawPatch.isEmpty) {
      throw const ChatToolException('分类修改没有可执行字段。');
    }
    final accounts = await _ledger.listAccounts(bookId);
    final target = _findCategoryTarget(selector, accounts);
    var name = target.name;
    String? parentId = target.parentAccountId;
    if (rawPatch.containsKey('name')) {
      name = _categoryNameArg(rawPatch['name']);
    }
    if (rawPatch.containsKey('makeRoot') && _boolArg(rawPatch['makeRoot'])) {
      parentId = null;
    }
    if (rawPatch.containsKey('parentCategoryName')) {
      final parentName = _stringArg(rawPatch['parentCategoryName']);
      if (parentName == null) {
        parentId = null;
      } else {
        final parent = _matchUniqueAccount(
          accounts.where(
            (account) =>
                account.type == target.type &&
                account.id != target.id &&
                account.parentAccountId == null,
          ),
          parentName,
          category: true,
        );
        if (parent == null) {
          throw ChatToolException('没有找到一级分类「$parentName」。');
        }
        if (accounts.any((account) => account.parentAccountId == target.id)) {
          throw const ChatToolException('已有子分类的一级分类不能改为二级分类。');
        }
        parentId = parent.id;
      }
    }
    if (accounts.any(
      (account) =>
          account.id != target.id &&
          account.type == target.type &&
          defaultCategoryComparisonKey(account.name) ==
              defaultCategoryComparisonKey(name),
    )) {
      throw ChatToolException('分类「$name」已存在。');
    }
    if (name == target.name && parentId == target.parentAccountId) {
      throw const ChatToolException('分类修改内容与当前一致。');
    }
    final byId = {for (final account in accounts) account.id: account};
    final beforeParentName = target.parentAccountId == null
        ? null
        : _categoryLabel(byId[target.parentAccountId]?.name);
    final parentName =
        parentId == null ? null : _categoryLabel(byId[parentId]?.name);
    final summary = '修改分类「${_categoryLabel(target.name)}」为「$name」'
        '${parentName == null ? '（一级）' : '（$parentName 下）'}';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.updateCategory,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.category,
          mutation: AiDataMutation.update,
          targetId: target.id,
          summary: summary,
          before: {
            'name': target.name,
            'type': target.type,
            'parent_account_id': target.parentAccountId,
            if (beforeParentName != null) 'parent_name': beforeParentName,
          },
          after: {
            'name': name,
            'type': target.type,
            'parent_account_id': parentId,
            if (parentName != null) 'parent_name': parentName,
          },
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_category_update',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareAccountCreate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final name = _accountNameArg(arguments['name']);
    final type = _balanceAccountType(arguments['type']);
    final accounts = await _ledger.listAccounts(bookId);
    if (accounts.any(
      (account) =>
          account.type == type && _normalize(account.name) == _normalize(name),
    )) {
      throw ChatToolException('$name账户已存在。');
    }
    final summary = '新增${type == 'asset' ? '资产' : '负债'}账户「$name」';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.createAccount,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.account,
          mutation: AiDataMutation.create,
          summary: summary,
          after: {'name': name, 'type': type},
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_account_create',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareAccountUpdate(
    Map<String, dynamic> arguments,
    String? conversationId,
    String? turnId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final selector = _mapArg(arguments['selector'], 'selector');
    final rawPatch = _mapArg(arguments['patch'], 'patch');
    final unknown = rawPatch.keys.where((key) => key != 'name').toList();
    if (unknown.isNotEmpty) {
      throw ChatToolException('不支持的账户修改字段：${unknown.join('、')}');
    }
    final query =
        _stringArg(selector['accountName']) ?? _stringArg(selector['name']);
    if (query == null) {
      throw const ChatToolException('请指定要修改的账户。');
    }
    final accounts = await _ledger.listAccounts(bookId);
    final target = _matchUniqueAccount(
      accounts.where(
        (account) => account.type == 'asset' || account.type == 'liability',
      ),
      query,
    );
    if (target == null) {
      throw ChatToolException('没有找到账户「$query」。');
    }
    final name = _accountNameArg(rawPatch['name']);
    if (name == target.name) {
      throw const ChatToolException('账户名称没有变化。');
    }
    if (accounts.any(
      (account) =>
          account.id != target.id &&
          account.type == target.type &&
          _normalize(account.name) == _normalize(name),
    )) {
      throw ChatToolException('账户「$name」已存在。');
    }
    final summary = '账户「${_accountLabel(target)}」改名为「$name」';
    final plan = await store.createDataPlan(
      conversationId: conversation,
      bookId: bookId,
      type: AiActionType.updateAccount,
      summary: summary,
      operations: [
        AiDataOperation(
          entity: AiDataEntity.account,
          mutation: AiDataMutation.update,
          targetId: target.id,
          summary: summary,
          before: {'name': target.name, 'type': target.type},
          after: {'name': name, 'type': target.type},
        ),
      ],
      scopeId: turnId,
    );
    return _dataPlanExecution(
      tool: 'prepare_account_update',
      arguments: arguments,
      plan: plan,
    );
  }

  Future<ChatToolExecution> _prepareTransactionUpdate(
    Map<String, dynamic> arguments,
    String? conversationId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final selector = _mapArg(arguments['selector'], 'selector');
    final rawPatch = _mapArg(arguments['patch'], 'patch');
    final targets = await _findEditableTargets(
      selector,
      conversationId: conversation,
      tool: 'prepare_transaction_update',
    );
    if (targets.isEmpty) {
      throw const ChatToolException(
        '没有找到符合条件的交易，请补充日期、金额、备注、分类或账户。',
      );
    }

    final accounts = await _ledger.listAccounts(bookId);
    if (targets.length > 1) {
      final categoryOnly =
          rawPatch.length == 1 && rawPatch.containsKey('categoryName');
      final kinds = targets.map((target) => target.kind).toSet();
      if (!categoryOnly ||
          kinds.length != 1 ||
          kinds.single == TransactionSummaryKind.transfer ||
          kinds.single == TransactionSummaryKind.adjustment) {
        return _ambiguousExecution(
          tool: 'prepare_transaction_update',
          arguments: arguments,
          targets: targets,
          conversationId: conversation,
          message: '找到多笔符合条件的交易，请补充日期、备注或金额后再试。',
        );
      }
      final patch = await _resolvePatch(
        target: targets.first,
        rawPatch: rawPatch,
        accounts: accounts,
      );
      final categoryName = patch.categoryName.value;
      if (categoryName == null) {
        throw const ChatToolException('没有找到目标分类。');
      }
      final changedTargets = [
        for (final target in targets)
          if (_hasEffectiveChange(target, patch)) target,
      ];
      if (changedTargets.isEmpty) {
        throw const ChatToolException('修改内容与当前交易相同。');
      }
      final plan = await store.createBatchCategoryPlan(
        conversationId: conversation,
        bookId: bookId,
        targets: changedTargets,
        patch: patch,
        categoryName: categoryName,
      );
      _consumeCandidate(selector, conversation);
      return _planExecution(
        tool: 'prepare_transaction_update',
        arguments: arguments,
        plan: plan,
        targets: changedTargets,
      );
    }

    final target = targets.single;
    final patch = await _resolvePatch(
      target: target,
      rawPatch: rawPatch,
      accounts: accounts,
    );
    if (patch.isEmpty) {
      throw const ChatToolException('没有可执行的修改字段。');
    }
    if (!_hasEffectiveChange(target, patch)) {
      throw const ChatToolException('修改内容与当前交易相同。');
    }
    final plan = await store.createUpdatePlan(
      conversationId: conversation,
      bookId: bookId,
      target: target,
      patch: patch,
    );
    _consumeCandidate(selector, conversation);
    return _planExecution(
      tool: 'prepare_transaction_update',
      arguments: arguments,
      plan: plan,
      targets: targets,
    );
  }

  Future<ChatToolExecution> _prepareTransactionDelete(
    Map<String, dynamic> arguments,
    String? conversationId,
  ) async {
    final store = _requirePlanStore();
    final conversation = _requireConversationId(conversationId);
    final selector = _mapArg(arguments['selector'], 'selector');
    final targets = await _findEditableTargets(
      selector,
      conversationId: conversation,
      tool: 'prepare_transaction_delete',
    );
    if (targets.isEmpty) {
      throw const ChatToolException(
        '没有找到符合条件的交易，请补充日期、金额、备注、分类或账户。',
      );
    }
    if (targets.length > 1) {
      return _ambiguousExecution(
        tool: 'prepare_transaction_delete',
        arguments: arguments,
        targets: targets,
        conversationId: conversation,
        message: '找到多笔符合条件的交易，请补充定位条件后重试；删除不会自动批量执行。',
      );
    }
    final plan = await store.createDeletePlan(
      conversationId: conversation,
      bookId: bookId,
      target: targets.single,
    );
    _consumeCandidate(selector, conversation);
    return _planExecution(
      tool: 'prepare_transaction_delete',
      arguments: arguments,
      plan: plan,
      targets: targets,
    );
  }

  ChatToolExecution _planExecution({
    required String tool,
    required Map<String, dynamic> arguments,
    required AiActionPlan plan,
    required List<EditableTransaction> targets,
  }) {
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: tool,
        arguments: arguments,
        result: plan.toModelJson(),
      ),
      actionPlan: plan,
      sources: [
        ChatSource(
          tool: tool,
          title: '修改预览',
          facts: [
            ChatFact(label: '目标', value: '${plan.targetCount} 笔'),
            ChatFact(
              label: '有效期',
              value: _dateOnly(plan.expiresAt.toLocal()),
            ),
          ],
          transactions: [
            for (final target in targets) _editableRef(target),
          ],
        ),
      ],
    );
  }

  ChatToolExecution _dataPlanExecution({
    required String tool,
    required Map<String, dynamic> arguments,
    required AiActionPlan plan,
  }) {
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: tool,
        arguments: arguments,
        result: plan.toModelJson(),
      ),
      actionPlan: plan,
      sources: [
        ChatSource(
          tool: tool,
          title: '修改预览',
          facts: [
            ChatFact(label: '操作', value: plan.summary),
            ChatFact(label: '目标', value: '${plan.targetCount} 项'),
          ],
        ),
      ],
    );
  }

  Future<_BudgetCategoryRef> _resolveBudgetCategory(
    Map<String, dynamic> arguments,
    List<Account> accounts,
  ) async {
    final allExpenses = _boolArg(arguments['allExpenses']);
    final categoryName = _stringArg(arguments['categoryName']);
    if (allExpenses && categoryName != null) {
      throw const ChatToolException('不能同时指定分类和全部支出。');
    }
    if (allExpenses) {
      return const _BudgetCategoryRef(id: '', name: '全部支出');
    }
    if (categoryName == null) {
      throw const ChatToolException('预算需要指定支出分类或全部支出。');
    }
    final category = _matchUniqueAccount(
      accounts.where((account) => account.type == 'expense'),
      categoryName,
      category: true,
    );
    if (category == null) {
      throw ChatToolException('没有找到支出分类「$categoryName」。');
    }
    return _BudgetCategoryRef(
      id: category.id,
      name: _categoryLabel(category.name),
    );
  }

  void _requireBudgetWrites() {
    if (!budgetWritesEnabled) {
      throw const ChatToolException(
        '当前使用远端预算模式，AI 暂不能修改远端预算。',
      );
    }
  }

  String _budgetNameArg(Object? raw, {required String fallback}) {
    final value = _stringArg(raw) ?? fallback;
    if (value.isEmpty) {
      throw const ChatToolException('预算名称不能为空。');
    }
    if (value.length > 40) {
      throw const ChatToolException('预算名称不能超过 40 个字符。');
    }
    return value;
  }

  Future<LocalBudgetRecord> _findBudgetTarget(
    Map<String, dynamic> selector,
    List<Account> accounts,
  ) async {
    final nameQuery =
        _stringArg(selector['budgetName']) ?? _stringArg(selector['name']);
    final categoryQuery = _stringArg(selector['categoryName']);
    final allExpenses = _boolArg(selector['allExpenses']);
    if (nameQuery == null && categoryQuery == null && !allExpenses) {
      throw const ChatToolException('请指定预算名称或分类。');
    }
    String? categoryId;
    if (categoryQuery != null) {
      final category = _matchUniqueAccount(
        accounts.where((account) => account.type == 'expense'),
        categoryQuery,
        category: true,
      );
      if (category == null) {
        throw ChatToolException('没有找到支出分类「$categoryQuery」。');
      }
      categoryId = category.id;
    }
    final budgets = await _budgets.list(bookId);
    final matches = [
      for (final budget in budgets)
        if ((nameQuery == null ||
                _normalize(budget.name).contains(_normalize(nameQuery))) &&
            (categoryId == null || budget.categoryAccountId == categoryId) &&
            (!allExpenses || budget.categoryAccountId.isEmpty))
          budget,
    ];
    if (matches.isEmpty) {
      throw const ChatToolException('没有找到符合条件的预算。');
    }
    if (matches.length > 1) {
      throw const ChatToolException(
        '找到多个符合条件的预算，请补充预算名称或分类。',
      );
    }
    return matches.single;
  }

  String _budgetCategoryLabel(String categoryId, List<Account> accounts) {
    if (categoryId.isEmpty) return '全部支出';
    for (final account in accounts) {
      if (account.id == categoryId) {
        return _categoryLabel(account.name);
      }
    }
    return '未知分类';
  }

  String _categoryType(Object? raw) {
    final value = _stringArg(raw)?.toLowerCase();
    return switch (value) {
      'expense' || '支出' => 'expense',
      'income' || '收入' => 'income',
      _ => throw const ChatToolException('分类类型必须是支出或收入。'),
    };
  }

  String _categoryNameArg(Object? raw) {
    final value = _stringArg(raw);
    if (value == null) {
      throw const ChatToolException('分类名称不能为空。');
    }
    if (value.length > 24) {
      throw const ChatToolException('分类名称不能超过 24 个字符。');
    }
    return value;
  }

  Account _findCategoryTarget(
    Map<String, dynamic> selector,
    List<Account> accounts,
  ) {
    final name =
        _stringArg(selector['categoryName']) ?? _stringArg(selector['name']);
    if (name == null) {
      throw const ChatToolException('请指定要修改的分类。');
    }
    final rawType = _stringArg(selector['type']);
    final type = rawType == null ? null : _categoryType(rawType);
    final matches = [
      for (final account in accounts)
        if ((account.type == 'expense' || account.type == 'income') &&
            (type == null || account.type == type))
          account,
    ];
    final target = _matchUniqueAccount(matches, name, category: true);
    if (target == null) {
      throw ChatToolException('没有找到分类「$name」。');
    }
    return target;
  }

  String _accountNameArg(Object? raw) {
    final value = _stringArg(raw);
    if (value == null) {
      throw const ChatToolException('账户名称不能为空。');
    }
    if (value.length > 40) {
      throw const ChatToolException('账户名称不能超过 40 个字符。');
    }
    return value;
  }

  String _balanceAccountType(Object? raw) {
    final value = _stringArg(raw)?.toLowerCase();
    return switch (value) {
      'asset' || '资产' => 'asset',
      'liability' || '负债' => 'liability',
      _ => throw const ChatToolException('账户类型必须是资产或负债。'),
    };
  }

  ChatToolExecution _ambiguousExecution({
    required String tool,
    required Map<String, dynamic> arguments,
    required List<EditableTransaction> targets,
    required String conversationId,
    required String message,
  }) {
    _purgeCandidateCache();
    final limited = targets.take(20).toList();
    final localRefs = <ChatTransactionRef>[];
    final publicCandidates = <Map<String, Object?>>[];
    for (final target in limited) {
      final reference = 'candidate-${const Uuid().v4()}';
      localRefs.add(
        _editableRef(
          target,
          reference: reference,
          candidateTool: tool,
        ),
      );
      _candidateCache[reference] = _CandidateCacheEntry(
        transactionId: target.id,
        conversationId: conversationId,
        tool: tool,
        createdAt: _clock().toUtc(),
      );
      publicCandidates.add({
        'reference': reference,
        'date': _dateOnly(target.occurredAt.toLocal()),
        'description': _truncate(target.description, 80),
        'amount': formatChatAmount(target.amountMinor),
        'kind': target.kind.name,
        if (target.categoryName != null)
          'category': _categoryLabel(target.categoryName),
        if (target.accountName != null)
          'account': _accountNameLabel(target.accountName),
      });
    }
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: tool,
        arguments: arguments,
        result: {
          'status': 'ambiguous',
          'message': message,
          'candidate_count': targets.length,
          'candidates': publicCandidates,
        },
      ),
      ambiguousCandidates: localRefs,
      sources: [
        ChatSource(
          tool: tool,
          title: '候选交易',
          facts: [
            ChatFact(label: '匹配', value: '${targets.length} 笔'),
            ChatFact(label: '展示', value: '${limited.length} 笔'),
          ],
          transactions: localRefs,
        ),
      ],
    );
  }

  Future<List<EditableTransaction>> _findEditableTargets(
    Map<String, dynamic> selector, {
    required String conversationId,
    required String tool,
  }) async {
    final reference = _stringArg(selector['candidateReference']) ??
        _stringArg(selector['reference']);
    if (reference != null) {
      _purgeCandidateCache();
      final cached = _candidateCache[reference];
      if (cached == null || cached.conversationId != conversationId) {
        throw const ChatToolException('候选交易已失效，请重新查询。');
      }
      if (cached.tool != tool) {
        throw const ChatToolException('候选交易与当前操作不匹配，请重新查询。');
      }
      if (!cached.userSelected) {
        throw const ChatToolException('请先在对话中明确选择候选交易。');
      }
      final target = await _ledger.getEditableTransaction(
        bookId: bookId,
        transactionId: cached.transactionId,
      );
      return target == null ? const [] : [target];
    }

    final allTime = _boolArg(selector['allTime']);
    final range = allTime ? null : _range(selector);
    final accounts = await _ledger.listAccounts(bookId);
    final amount = selector['amountYuan'] == null
        ? null
        : _parseRequiredYuanMinor(selector['amountYuan'].toString());
    if (amount != null && amount <= BigInt.zero) {
      throw const ChatToolException('筛选金额必须大于 0。');
    }
    final keyword = _stringArg(selector['keyword'])?.toLowerCase();
    final category = _stringArg(selector['category']);
    final account = _stringArg(selector['account']);
    final kind = _parseKind(selector['kind']);
    var summaries = range == null
        ? await _ledger.watchSummariesSync(bookId)
        : await _ledger.watchSummariesSync(
            bookId,
            monthStart: range.startUtc,
            monthEnd: range.endExclusiveUtc,
          );
    summaries = [
      for (final transaction in summaries)
        if (transaction.kind != TransactionSummaryKind.adjustment &&
            transaction.entryCount == 2 &&
            (kind == null || transaction.kind == kind) &&
            (amount == null || transaction.amountMinor == amount) &&
            (keyword == null || _matchesKeyword(transaction, keyword)) &&
            (category == null ||
                _matchesCategoryQuery(transaction, category, accounts)) &&
            (account == null ||
                _matchesAccountQuery(transaction, account, accounts)))
          transaction,
    ];
    summaries.sort(
      (left, right) => right.occurredAt.compareTo(left.occurredAt),
    );
    if (summaries.length > 50) {
      throw const ChatToolException('匹配超过 50 笔交易，请缩小查询范围。');
    }
    final result = <EditableTransaction>[];
    for (final summary in summaries) {
      final target = await _ledger.getEditableTransaction(
        bookId: bookId,
        transactionId: summary.id,
      );
      if (target != null && target.isAiEditable) result.add(target);
    }
    return result;
  }

  void _consumeCandidate(
    Map<String, dynamic> selector,
    String conversationId,
  ) {
    final reference = _stringArg(selector['candidateReference']) ??
        _stringArg(selector['reference']);
    if (reference == null) return;
    final entry = _candidateCache[reference];
    if (entry != null && entry.conversationId == conversationId) {
      entry.userSelected = false;
    }
  }

  Future<AiTransactionPatch> _resolvePatch({
    required EditableTransaction target,
    required Map<String, dynamic> rawPatch,
    required List<Account> accounts,
  }) async {
    const allowed = {
      'occurredAt',
      'amountYuan',
      'description',
      'categoryName',
      'accountName',
      'fromAccountName',
      'toAccountName',
    };
    final unknown =
        rawPatch.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) {
      throw ChatToolException('不支持的修改字段：${unknown.join('、')}');
    }

    var occurredAt = const PatchValue<DateTime>.absent();
    if (rawPatch.containsKey('occurredAt')) {
      final date = _optionalDate(rawPatch['occurredAt']);
      if (date == null) {
        throw const ChatToolException('修改日期不合法。');
      }
      final current = target.occurredAt.toLocal();
      occurredAt = PatchValue<DateTime>.present(
        DateTime(
          date.year,
          date.month,
          date.day,
          current.hour,
          current.minute,
          current.second,
          current.millisecond,
          current.microsecond,
        ),
      );
    }

    var amountMinor = const PatchValue<BigInt>.absent();
    if (rawPatch.containsKey('amountYuan')) {
      final text = _stringArg(rawPatch['amountYuan']);
      if (text == null) {
        throw const ChatToolException('修改金额不能为空。');
      }
      final value = _parseRequiredYuanMinor(text);
      if (value <= BigInt.zero) {
        throw const ChatToolException('修改金额必须大于 0。');
      }
      amountMinor = PatchValue<BigInt>.present(value);
    }

    var description = const PatchValue<String?>.absent();
    if (rawPatch.containsKey('description')) {
      final value = rawPatch['description']?.toString().trim() ?? '';
      if (value.length > 120) {
        throw const ChatToolException('交易备注不能超过 120 个字符。');
      }
      description = PatchValue<String?>.present(
        value.isEmpty ? null : value,
      );
    }

    var categoryAccountId = const PatchValue<String>.absent();
    var categoryName = const PatchValue<String>.absent();
    if (rawPatch.containsKey('categoryName')) {
      if (target.kind == TransactionSummaryKind.transfer ||
          target.kind == TransactionSummaryKind.adjustment) {
        throw const ChatToolException('转账或调整交易不支持修改收支分类。');
      }
      final name = _stringArg(rawPatch['categoryName']);
      if (name == null) {
        throw const ChatToolException('目标分类不能为空。');
      }
      final category = _matchUniqueAccount(
        accounts.where((account) => account.type == target.kind.name),
        name,
        category: true,
      );
      if (category == null) {
        throw ChatToolException('没有找到分类「$name」。');
      }
      categoryAccountId = PatchValue<String>.present(category.id);
      categoryName = PatchValue<String>.present(_categoryLabel(category.name));
    }

    var accountId = const PatchValue<String>.absent();
    var accountName = const PatchValue<String>.absent();
    var toAccountId = const PatchValue<String>.absent();
    var toAccountName = const PatchValue<String>.absent();
    final balanceAccounts = accounts.where(
      (account) => account.type == 'asset' || account.type == 'liability',
    );
    if (target.kind == TransactionSummaryKind.transfer) {
      final fromName = _stringArg(rawPatch['fromAccountName']) ??
          _stringArg(rawPatch['accountName']);
      if (fromName != null) {
        final from = _matchUniqueAccount(balanceAccounts, fromName);
        if (from == null) {
          throw ChatToolException('没有找到账户「$fromName」。');
        }
        accountId = PatchValue<String>.present(from.id);
        accountName = PatchValue<String>.present(_accountLabel(from));
      }
      final toName = _stringArg(rawPatch['toAccountName']);
      if (toName != null) {
        final to = _matchUniqueAccount(balanceAccounts, toName);
        if (to == null) {
          throw ChatToolException('没有找到转入账户「$toName」。');
        }
        toAccountId = PatchValue<String>.present(to.id);
        toAccountName = PatchValue<String>.present(_accountLabel(to));
      }
    } else {
      if (rawPatch.containsKey('fromAccountName') ||
          rawPatch.containsKey('toAccountName')) {
        throw const ChatToolException('该交易不支持转入/转出账户字段。');
      }
      final name = _stringArg(rawPatch['accountName']);
      if (name != null) {
        final account = _matchUniqueAccount(balanceAccounts, name);
        if (account == null) {
          throw ChatToolException('没有找到账户「$name」。');
        }
        accountId = PatchValue<String>.present(account.id);
        accountName = PatchValue<String>.present(_accountLabel(account));
      }
    }

    final patch = AiTransactionPatch(
      occurredAt: occurredAt,
      amountMinor: amountMinor,
      description: description,
      categoryAccountId: categoryAccountId,
      categoryName: categoryName,
      accountId: accountId,
      accountName: accountName,
      toAccountId: toAccountId,
      toAccountName: toAccountName,
    );
    if (patch.isEmpty) {
      throw const ChatToolException('没有可执行的修改字段。');
    }
    if (target.kind == TransactionSummaryKind.transfer) {
      final nextAccount =
          patch.accountId.isPresent ? patch.accountId.value : target.accountId;
      final nextToAccount = patch.toAccountId.isPresent
          ? patch.toAccountId.value
          : target.toAccountId;
      if (nextAccount != null &&
          nextToAccount != null &&
          nextAccount == nextToAccount) {
        throw const ChatToolException('转出账户和转入账户不能相同。');
      }
    }
    return patch;
  }

  bool _hasEffectiveChange(
    EditableTransaction target,
    AiTransactionPatch patch,
  ) {
    final next = patch.apply(target);
    return next.occurredAt.toUtc() != target.occurredAt.toUtc() ||
        next.amountMinor != target.amountMinor ||
        next.description != target.description ||
        next.categoryAccountId != target.categoryAccountId ||
        next.accountId != target.accountId ||
        next.toAccountId != target.toAccountId;
  }

  bool _matchesAccountQuery(
    TransactionSummary transaction,
    String query,
    List<Account> accounts,
  ) {
    final normalized = _normalize(query);
    final accountsById = {for (final account in accounts) account.id: account};
    final matched = _matchAccount(
      accounts.where(
        (account) => account.type == 'asset' || account.type == 'liability',
      ),
      query,
    );
    if (matched != null &&
        (transaction.accountId == matched.id ||
            transaction.toAccountId == matched.id)) {
      return true;
    }
    final labels = [
      _accountLabel(accountsById[transaction.accountId]),
      _accountLabel(accountsById[transaction.toAccountId]),
      transaction.accountName ?? '',
    ];
    return labels.any((label) => _normalize(label).contains(normalized));
  }

  Account? _matchUniqueAccount(
    Iterable<Account> accounts,
    String query, {
    bool category = false,
  }) {
    final normalizedQuery = _normalize(query);
    final exact = <Account>{};
    for (final account in accounts) {
      if (_normalize(account.name) == normalizedQuery ||
          _normalize(_accountLabel(account)) == normalizedQuery ||
          (category &&
              _normalize(localizedDefaultCategoryName(account.name) ?? '') ==
                  normalizedQuery)) {
        exact.add(account);
      }
    }
    if (exact.length == 1) return exact.first;
    if (exact.length > 1) {
      throw ChatToolException('名称「$query」匹配到多个账户，请使用完整名称。');
    }
    final fuzzy = <Account>{};
    for (final account in accounts) {
      final values = [
        _normalize(account.name),
        _normalize(_accountLabel(account)),
      ];
      if (values.any(
        (value) =>
            value.isNotEmpty &&
            (value.contains(normalizedQuery) ||
                normalizedQuery.contains(value)),
      )) {
        fuzzy.add(account);
      }
    }
    if (fuzzy.length == 1) return fuzzy.first;
    if (fuzzy.length > 1) {
      throw ChatToolException('名称「$query」匹配到多个账户，请使用完整名称。');
    }
    return null;
  }

  AiActionPlanStore _requirePlanStore() {
    final store = planStore;
    if (store == null) {
      throw const ChatToolException('修改计划存储尚未配置。');
    }
    return store;
  }

  String _requireConversationId(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      throw const ChatToolException('修改计划缺少本地会话。');
    }
    return trimmed;
  }

  Map<String, dynamic> _mapArg(Object? raw, String name) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw ChatToolException('$name 必须是 JSON 对象。');
  }

  void _purgeCandidateCache() {
    final cutoff = _clock().toUtc().subtract(const Duration(minutes: 10));
    _candidateCache.removeWhere(
      (_, entry) => entry.createdAt.isBefore(cutoff),
    );
  }

  ChatTransactionRef _editableRef(
    EditableTransaction transaction, {
    String? reference,
    String? candidateTool,
  }) {
    return ChatTransactionRef(
      id: transaction.id,
      occurredAt: transaction.occurredAt,
      kind: transaction.kind.name,
      amount: formatChatAmount(transaction.amountMinor),
      reference: reference,
      candidateTool: candidateTool,
      description: _truncate(transaction.description, 80),
      categoryName: _categoryLabel(transaction.categoryName),
      accountName: _accountNameLabel(transaction.accountName),
    );
  }

  Future<ChatToolExecution> _openTransactions(
    Map<String, dynamic> arguments,
  ) async {
    final allTime = _boolArg(arguments['allTime']);
    final range = allTime ? null : _range(arguments);
    final filters = {
      if (range != null) 'from': _dateOnly(range.from),
      if (range != null) 'to': _dateOnly(range.to),
      if (allTime) 'period': 'all_time',
      if (_stringArg(arguments['category']) case final category?)
        'category': category,
      if (_stringArg(arguments['keyword']) case final keyword?)
        'keyword': keyword,
      if (_parseKind(arguments['kind']) case final kind?) 'kind': kind.name,
    };
    final action = ChatAction(type: 'open_transactions', filters: filters);
    return ChatToolExecution(
      observation: ChatToolObservation(
        tool: 'open_transactions',
        arguments: arguments,
        result: {'page': 'transactions', 'filters': filters},
      ),
      action: action,
      sources: [
        ChatSource(
          tool: 'open_transactions',
          title: '流水筛选',
          conditions: filters,
          facts: const [ChatFact(label: '状态', value: '等待打开流水页')],
        ),
      ],
    );
  }

  _DateRange _range(Map<String, dynamic> arguments) {
    final now = _clock();
    final from =
        _optionalDate(arguments['from']) ?? DateTime(now.year, now.month);
    final to = _optionalDate(arguments['to']) ??
        DateTime(now.year, now.month, now.day);
    return _validateRange(from, to);
  }

  _DateRange _monthRange(Object? rawMonth) {
    final monthText = _stringArg(rawMonth);
    if (monthText != null) {
      final match = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(monthText);
      if (match == null) {
        throw const ChatToolException('month 必须使用 YYYY-MM 格式。');
      }
      final year = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      if (month < 1 || month > 12) {
        throw const ChatToolException('month 不合法。');
      }
      final start = DateTime(year, month);
      return _validateRange(start, DateTime(year, month + 1, 0));
    }
    final now = _clock();
    return _validateRange(DateTime(now.year, now.month), now);
  }

  _DateRange _validateRange(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    if (end.isBefore(start)) {
      throw const ChatToolException('结束日期不能早于开始日期。');
    }
    if (end.difference(start).inDays > 366) {
      throw const ChatToolException('单次查询范围不能超过 366 天。');
    }
    return _DateRange(
      from: start,
      to: end,
      startUtc: start.toUtc(),
      endExclusiveUtc: DateTime(end.year, end.month, end.day + 1).toUtc(),
    );
  }

  DateTime? _optionalDate(Object? raw) {
    final text = _stringArg(raw);
    if (text == null) return null;
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(text);
    if (match == null) {
      throw const ChatToolException('日期必须使用 YYYY-MM-DD 格式。');
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw const ChatToolException('日期不合法。');
    }
    return parsed;
  }

  String? _stringArg(Object? value) {
    final text = value?.toString().trim();
    if (text != null && text.length > 500) {
      throw const ChatToolException('工具参数过长。');
    }
    return text == null || text.isEmpty ? null : text;
  }

  TransactionSummaryKind? _parseKind(Object? raw) {
    final value = _stringArg(raw)?.toLowerCase();
    return switch (value) {
      'expense' || '支出' => TransactionSummaryKind.expense,
      'income' || '收入' => TransactionSummaryKind.income,
      'transfer' || '转账' => TransactionSummaryKind.transfer,
      'adjustment' || '调整' => TransactionSummaryKind.adjustment,
      null => null,
      _ => throw ChatToolException('不支持的流水类型：$value'),
    };
  }

  BigInt? _parseOptionalYuanMinor(Object? raw) {
    final text = _stringArg(raw);
    if (text == null) return null;
    final value = _parseRequiredYuanMinor(text);
    if (value < BigInt.zero) {
      throw const ChatToolException('金额筛选不能为负数。');
    }
    return value;
  }

  BigInt _parseRequiredYuanMinor(String value) {
    final match = RegExp(r'^(\d{1,12})(?:\.(\d{1,2}))?$').firstMatch(value);
    if (match == null) {
      throw ChatToolException('金额格式不正确：$value');
    }
    final yuan = BigInt.parse(match.group(1)!);
    final cents = (match.group(2) ?? '').padRight(2, '0').substring(0, 2);
    return yuan * BigInt.from(100) + BigInt.parse(cents);
  }

  int _parseLimit(Object? raw) {
    if (raw == null) return 20;
    final value = int.tryParse(raw.toString());
    if (value == null || value < 1) {
      throw const ChatToolException('limit 必须是 1 到 50 的整数。');
    }
    return value.clamp(1, 50);
  }

  bool _boolArg(Object? raw) {
    if (raw is bool) return raw;
    final value = raw?.toString().trim().toLowerCase();
    return value == 'true' || value == '1' || value == 'yes';
  }

  bool _matchesKeyword(TransactionSummary transaction, String keyword) {
    final haystack = [
      transaction.description,
      transaction.categoryName,
      transaction.accountName,
      formatChatAmount(transaction.amountMinor),
    ].whereType<String>().join(' ').toLowerCase();
    return haystack.contains(keyword);
  }

  bool _matchesCategoryQuery(
    TransactionSummary transaction,
    String query,
    List<Account> accounts,
  ) {
    final target = _matchAccount(
      accounts.where(
        (account) => account.type == 'expense' || account.type == 'income',
      ),
      query,
      category: true,
    );
    if (target == null) {
      return _categoryLabel(
        transaction.categoryName,
      ).toLowerCase().contains(query.toLowerCase());
    }
    final parentById = {
      for (final account in accounts) account.id: account.parentAccountId,
    };
    var current = transaction.categoryAccountId;
    while (current != null && current.isNotEmpty) {
      if (current == target.id) return true;
      current = parentById[current];
    }
    return false;
  }

  Account? _matchAccount(
    Iterable<Account> accounts,
    String query, {
    bool category = false,
  }) {
    final normalizedQuery = _normalize(query);
    final exact = accounts.where((account) {
      return _normalize(account.name) == normalizedQuery ||
          _normalize(_accountLabel(account)) == normalizedQuery ||
          (category &&
              _normalize(localizedDefaultCategoryName(account.name) ?? '') ==
                  normalizedQuery);
    }).toList();
    if (exact.isNotEmpty) {
      exact.sort(
        (left, right) => left.name.length.compareTo(right.name.length),
      );
      return exact.first;
    }
    if (normalizedQuery.length < 2) return null;
    final fuzzy = accounts.where((account) {
      final values = [
        _normalize(account.name),
        _normalize(_accountLabel(account)),
      ];
      return values.any(
        (value) =>
            value.isNotEmpty &&
            (value.contains(normalizedQuery) ||
                normalizedQuery.contains(value)),
      );
    }).toList();
    if (fuzzy.isEmpty) return null;
    fuzzy.sort((left, right) => left.name.length.compareTo(right.name.length));
    return fuzzy.first;
  }

  String _normalize(String value) {
    return value.toLowerCase().replaceAll(
          RegExp(r'[\s_\-—·,，。.!！?？:：/\\()（）]'),
          '',
        );
  }

  ChatTransactionRef _transactionRef(TransactionSummary transaction) {
    return ChatTransactionRef(
      id: transaction.id,
      occurredAt: transaction.occurredAt,
      kind: transaction.kind.name,
      amount: formatChatAmount(transaction.amountMinor),
      description: _truncate(transaction.description?.trim(), 80),
      categoryName: _categoryLabel(transaction.categoryName),
      accountName: _accountNameLabel(transaction.accountName),
    );
  }

  Map<String, Object?> _publicTransaction(TransactionSummary transaction) {
    final local = transaction.occurredAt.toLocal();
    final note = transaction.description?.trim() ?? '';
    return {
      'date': _dateOnly(local),
      'time':
          '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}',
      'kind': transaction.kind.name,
      'amount': formatChatAmount(transaction.amountMinor),
      'category': _categoryLabel(transaction.categoryName),
      if (transaction.accountName != null)
        'account': _accountNameLabel(transaction.accountName),
      if (note.isNotEmpty) 'note': _truncate(note, 80),
    };
  }

  List<Map<String, Object?>> _encodeBuckets(
    Map<String, _AmountBucket> buckets,
  ) {
    final rows = buckets.entries.toList()
      ..sort((left, right) => right.value.amount.compareTo(left.value.amount));
    return [
      for (final entry in rows)
        {
          'name': entry.key,
          'amount': formatChatAmount(entry.value.amount),
          'count': entry.value.count,
        },
    ];
  }

  List<Map<String, Object?>> _encodeMonthlyFlow(
    Map<String, _MonthlyFlow> flow,
  ) {
    final keys = flow.keys.toList()..sort();
    return [
      for (final key in keys)
        {
          'month': key,
          'income': formatChatAmount(flow[key]!.income),
          'expense': formatChatAmount(flow[key]!.expense),
          'balance': formatChatAmount(flow[key]!.income - flow[key]!.expense),
        },
    ];
  }

  List<Map<String, Object?>> _encodeCategoryChanges({
    required Map<String, _AmountBucket> current,
    required Map<String, _AmountBucket> previous,
  }) {
    final names = {...current.keys, ...previous.keys};
    final rows = [
      for (final name in names)
        {
          'name': name,
          'current': formatChatAmount(
            current[name]?.amount ?? BigInt.zero,
          ),
          'previous': formatChatAmount(
            previous[name]?.amount ?? BigInt.zero,
          ),
          'delta': formatChatAmount(
            (current[name]?.amount ?? BigInt.zero) -
                (previous[name]?.amount ?? BigInt.zero),
          ),
          '_deltaMinor': (current[name]?.amount ?? BigInt.zero) -
              (previous[name]?.amount ?? BigInt.zero),
        },
    ];
    rows.sort(
      (left, right) => (right['_deltaMinor'] as BigInt)
          .compareTo(left['_deltaMinor'] as BigInt),
    );
    return [
      for (final row in rows) row..remove('_deltaMinor'),
    ];
  }

  String _categoryLabel(String? raw) {
    final name = raw?.trim() ?? '';
    if (name.isEmpty) return '未分类';
    return localizedDefaultCategoryName(name) ?? name;
  }

  String _accountLabel(Account? account) {
    if (account == null) return '未指定';
    return _accountNameLabel(account.name);
  }

  String _accountNameLabel(String? raw) {
    final name = raw?.trim() ?? '';
    if (name.isEmpty) return '未指定';
    return switch (name) {
      'Cash' => '现金',
      'Bank' => '银行卡',
      'Transfer' => '账户转账',
      _ => localizedDefaultCategoryName(name) ?? name,
    };
  }

  String _dateOnly(DateTime value) {
    final local = value.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  String _truncate(String? value, int maxLength) {
    final text = value ?? '';
    return text.length <= maxLength ? text : '${text.substring(0, maxLength)}…';
  }
}

class _DateRange {
  const _DateRange({
    required this.from,
    required this.to,
    required this.startUtc,
    required this.endExclusiveUtc,
  });

  final DateTime from;
  final DateTime to;
  final DateTime startUtc;
  final DateTime endExclusiveUtc;
}

class _BudgetCategoryRef {
  const _BudgetCategoryRef({required this.id, required this.name});

  final String id;
  final String name;
}

class _AmountBucket {
  BigInt amount = BigInt.zero;
  int count = 0;

  void add(BigInt value) {
    amount += value;
    count += 1;
  }
}

class _MonthlyFlow {
  BigInt income = BigInt.zero;
  BigInt expense = BigInt.zero;
}

class _CandidateCacheEntry {
  _CandidateCacheEntry({
    required this.transactionId,
    required this.conversationId,
    required this.tool,
    required this.createdAt,
  });

  final String transactionId;
  final String conversationId;
  final String tool;
  final DateTime createdAt;
  bool userSelected = false;
}
