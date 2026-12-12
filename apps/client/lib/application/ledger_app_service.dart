import 'package:ledger_domain/ledger_domain.dart' as domain;

import '../data/database.dart';
import '../data/ledger_repository.dart';
import '../data/local_budget_repository.dart';
import '../domain/default_categories.dart';
import '../domain/ids.dart';
import '../l10n/l10n.dart';

class LedgerAppService {
  LedgerAppService(
    this._repo, {
    String bookId = defaultBookId,
    LocalBudgetRepository? budgetRepository,
  })  : bookId = domain.BookId(bookId),
        _budgets = budgetRepository;

  final LedgerRepository _repo;
  final LocalBudgetRepository? _budgets;
  static const factory = domain.TransactionFactory();
  final domain.BookId bookId;

  /// Builds a stable mutation id when the caller supplies a
  /// [clientEventId] (used by the auto-ledger pipeline). The namespace
  /// prefix keeps auto-ledger mutations separate from user-typed ones
  /// and makes them identifiable on the server side.
  String _resolveMutationId({String? source, String? clientEventId}) {
    if (clientEventId == null || clientEventId.isEmpty) {
      return _repo.newId();
    }
    final trimmed = clientEventId.trim();
    if (source == 'auto_ledger') {
      return 'auto:${bookId.value}:$trimmed';
    }
    return 'evt:${bookId.value}:$trimmed';
  }

  Future<void> createExpense({
    required String expenseAccountId,
    required String fundingAccountId,
    required BigInt amountMinor,
    String? description,
    DateTime? occurredAt,
    String? source,
    String? clientEventId,
    String? sourceEventFingerprint,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    final expense =
        _asDomain(accounts.firstWhere((a) => a.id == expenseAccountId));
    final funding =
        _asDomain(accounts.firstWhere((a) => a.id == fundingAccountId));
    final mutationId =
        _resolveMutationId(source: source, clientEventId: clientEventId);
    final tx = factory.expense(
      id: domain.TransactionId(_repo.newId()),
      bookId: bookId,
      occurredAt: (occurredAt ?? DateTime.now()).toUtc(),
      expenseAccount: expense,
      fundingAccount: funding,
      amount: domain.Money(
        minorUnits: amountMinor,
        currency: domain.CurrencyCode.cny,
      ),
      description: description,
      source: source,
      sourceEventFingerprint: sourceEventFingerprint,
    );
    await _repo.saveDomainTransaction(
      tx,
      mutationId: mutationId,
      sourceEventFingerprint: sourceEventFingerprint,
    );
  }

  Future<void> createIncome({
    required String incomeAccountId,
    required String depositAccountId,
    required BigInt amountMinor,
    String? description,
    DateTime? occurredAt,
    String? source,
    String? clientEventId,
    String? sourceEventFingerprint,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    final income =
        _asDomain(accounts.firstWhere((a) => a.id == incomeAccountId));
    final deposit =
        _asDomain(accounts.firstWhere((a) => a.id == depositAccountId));
    final mutationId =
        _resolveMutationId(source: source, clientEventId: clientEventId);
    final tx = factory.income(
      id: domain.TransactionId(_repo.newId()),
      bookId: bookId,
      occurredAt: (occurredAt ?? DateTime.now()).toUtc(),
      incomeAccount: income,
      depositAccount: deposit,
      amount: domain.Money(
        minorUnits: amountMinor,
        currency: domain.CurrencyCode.cny,
      ),
      description: description,
      source: source,
      sourceEventFingerprint: sourceEventFingerprint,
    );
    await _repo.saveDomainTransaction(
      tx,
      mutationId: mutationId,
      sourceEventFingerprint: sourceEventFingerprint,
    );
  }

  Future<void> createTransfer({
    required String fromAccountId,
    required String toAccountId,
    required BigInt amountMinor,
    String? description,
    DateTime? occurredAt,
    String? source,
    String? clientEventId,
    String? sourceEventFingerprint,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    final from = _asDomain(accounts.firstWhere((a) => a.id == fromAccountId));
    final to = _asDomain(accounts.firstWhere((a) => a.id == toAccountId));
    final mutationId =
        _resolveMutationId(source: source, clientEventId: clientEventId);
    final tx = factory.transfer(
      id: domain.TransactionId(_repo.newId()),
      bookId: bookId,
      occurredAt: (occurredAt ?? DateTime.now()).toUtc(),
      from: from,
      to: to,
      amount: domain.Money(
        minorUnits: amountMinor,
        currency: domain.CurrencyCode.cny,
      ),
      description: description,
      source: source,
      sourceEventFingerprint: sourceEventFingerprint,
    );
    await _repo.saveDomainTransaction(
      tx,
      mutationId: mutationId,
      sourceEventFingerprint: sourceEventFingerprint,
    );
  }

  Future<void> updateExpense({
    required String transactionId,
    required DateTime occurredAt,
    required int version,
    required String expenseAccountId,
    required String fundingAccountId,
    required BigInt amountMinor,
    String? description,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    final expense =
        _asDomain(accounts.firstWhere((a) => a.id == expenseAccountId));
    final funding =
        _asDomain(accounts.firstWhere((a) => a.id == fundingAccountId));
    final tx = factory.expense(
      id: domain.TransactionId(transactionId),
      bookId: bookId,
      occurredAt: occurredAt.toUtc(),
      expenseAccount: expense,
      fundingAccount: funding,
      amount: domain.Money(
        minorUnits: amountMinor,
        currency: domain.CurrencyCode.cny,
      ),
      description: description,
    );
    await _repo.updateDomainTransaction(
      tx,
      baseVersion: version,
      mutationId: _repo.newId(),
    );
  }

  Future<void> updateIncome({
    required String transactionId,
    required DateTime occurredAt,
    required int version,
    required String incomeAccountId,
    required String depositAccountId,
    required BigInt amountMinor,
    String? description,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    final income =
        _asDomain(accounts.firstWhere((a) => a.id == incomeAccountId));
    final deposit =
        _asDomain(accounts.firstWhere((a) => a.id == depositAccountId));
    final tx = factory.income(
      id: domain.TransactionId(transactionId),
      bookId: bookId,
      occurredAt: occurredAt.toUtc(),
      incomeAccount: income,
      depositAccount: deposit,
      amount: domain.Money(
        minorUnits: amountMinor,
        currency: domain.CurrencyCode.cny,
      ),
      description: description,
    );
    await _repo.updateDomainTransaction(
      tx,
      baseVersion: version,
      mutationId: _repo.newId(),
    );
  }

  Future<void> updateTransfer({
    required String transactionId,
    required DateTime occurredAt,
    required int version,
    required String fromAccountId,
    required String toAccountId,
    required BigInt amountMinor,
    String? description,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    final from = _asDomain(accounts.firstWhere((a) => a.id == fromAccountId));
    final to = _asDomain(accounts.firstWhere((a) => a.id == toAccountId));
    final tx = factory.transfer(
      id: domain.TransactionId(transactionId),
      bookId: bookId,
      occurredAt: occurredAt.toUtc(),
      from: from,
      to: to,
      amount: domain.Money(
        minorUnits: amountMinor,
        currency: domain.CurrencyCode.cny,
      ),
      description: description,
    );
    await _repo.updateDomainTransaction(
      tx,
      baseVersion: version,
      mutationId: _repo.newId(),
    );
  }

  Future<void> updateTransactionFromAi({
    required EditableTransaction current,
    required EditableTransaction next,
  }) {
    return updateTransactionsFromAi([
      AiResolvedTransactionUpdate(current: current, next: next),
    ]);
  }

  Future<void> updateTransactionsFromAi(
    List<AiResolvedTransactionUpdate> updates,
  ) async {
    if (updates.isEmpty) return;
    final accounts = await _repo.listAccounts(bookId.value);
    final accountsById = {for (final account in accounts) account.id: account};
    final domainUpdates = <DomainTransactionUpdate>[];
    for (final update in updates) {
      final current = update.current;
      final next = update.next;
      if (current.id != next.id ||
          current.bookId != bookId.value ||
          next.bookId != bookId.value) {
        throw StaleTransactionException('交易不属于当前账本。');
      }
      if (current.kind != next.kind) {
        throw StateError('AI 修改暂不支持改变交易类型。');
      }
      if (next.amountMinor <= BigInt.zero) {
        throw StateError('金额必须大于 0。');
      }
      final tx = _buildAiTransaction(next, accountsById, current);
      domainUpdates.add(
        DomainTransactionUpdate(
          transaction: tx,
          baseVersion: current.version,
          mutationId: _repo.newId(),
        ),
      );
    }
    await _repo.applyDomainTransactionBatch(domainUpdates);
  }

  Future<void> deleteTransactionFromAi({
    required String transactionId,
    required int baseVersion,
  }) {
    return _repo.softDeleteTransaction(
      transactionId,
      bookId.value,
      expectedVersion: baseVersion,
      mutationId: _repo.newId(),
    );
  }

  domain.LedgerTransaction _buildAiTransaction(
    EditableTransaction next,
    Map<String, Account> accountsById,
    EditableTransaction current,
  ) {
    Account requireAccount(String? id) {
      final account = id == null ? null : accountsById[id];
      if (account == null) {
        throw StateError('交易引用的账户不存在。');
      }
      return account;
    }

    final amount = domain.Money(
      minorUnits: next.amountMinor,
      currency: domain.CurrencyCode.cny,
    );
    switch (next.kind) {
      case TransactionSummaryKind.expense:
        return factory.expense(
          id: domain.TransactionId(next.id),
          bookId: bookId,
          occurredAt: next.occurredAt.toUtc(),
          expenseAccount: _asDomain(requireAccount(next.categoryAccountId)),
          fundingAccount: _asDomain(requireAccount(next.accountId)),
          amount: amount,
          description: next.description,
          source: current.source,
          sourceEventFingerprint: current.sourceEventFingerprint,
        );
      case TransactionSummaryKind.income:
        return factory.income(
          id: domain.TransactionId(next.id),
          bookId: bookId,
          occurredAt: next.occurredAt.toUtc(),
          incomeAccount: _asDomain(requireAccount(next.categoryAccountId)),
          depositAccount: _asDomain(requireAccount(next.accountId)),
          amount: amount,
          description: next.description,
          source: current.source,
          sourceEventFingerprint: current.sourceEventFingerprint,
        );
      case TransactionSummaryKind.transfer:
        return factory.transfer(
          id: domain.TransactionId(next.id),
          bookId: bookId,
          occurredAt: next.occurredAt.toUtc(),
          from: _asDomain(requireAccount(next.accountId)),
          to: _asDomain(requireAccount(next.toAccountId)),
          amount: amount,
          description: next.description,
          source: current.source,
          sourceEventFingerprint: current.sourceEventFingerprint,
        );
      case TransactionSummaryKind.adjustment:
        throw StateError('AI 修改暂不支持 adjustment。');
    }
  }

  Future<void> deleteTransaction(String txId) {
    return _repo.softDeleteTransaction(txId, bookId.value);
  }

  Future<void> createAccount({
    required String name,
    required String type,
  }) {
    return _repo.createLocalAccount(
      id: accountId(bookId.value, _repo.newId()),
      bookId: bookId.value,
      name: name,
      type: type,
    );
  }

  Future<void> renameAccount({
    required String accountId,
    required String name,
  }) {
    final normalized = name.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(name, 'name', '账户名称不能为空');
    }
    if (normalized.length > 40) {
      throw ArgumentError.value(name, 'name', '账户名称不能超过 40 个字符');
    }
    return _repo.renameLocalAccount(id: accountId, name: normalized);
  }

  Future<void> createBudget({
    required String id,
    required String name,
    required BigInt amountMinor,
    required String categoryAccountId,
  }) {
    final budgets = _budgets;
    if (budgets == null) {
      throw StateError('budget repository is not configured');
    }
    final normalized = _budgetName(name);
    if (amountMinor <= BigInt.zero) {
      throw ArgumentError.value(amountMinor, 'amountMinor', '预算必须大于 0');
    }
    return budgets.insert(
      id: id,
      bookId: bookId.value,
      name: normalized,
      amountMinor: amountMinor,
      categoryAccountId: categoryAccountId,
    );
  }

  Future<void> updateBudget({
    required String id,
    required String name,
    required BigInt amountMinor,
    required String categoryAccountId,
  }) {
    final budgets = _budgets;
    if (budgets == null) {
      throw StateError('budget repository is not configured');
    }
    if (amountMinor <= BigInt.zero) {
      throw ArgumentError.value(amountMinor, 'amountMinor', '预算必须大于 0');
    }
    return budgets.update(
      id: id,
      bookId: bookId.value,
      name: _budgetName(name),
      amountMinor: amountMinor,
      categoryAccountId: categoryAccountId,
    );
  }

  Future<void> deleteBudget(String id) {
    final budgets = _budgets;
    if (budgets == null) {
      throw StateError('budget repository is not configured');
    }
    return budgets.deleteForBook(id: id, bookId: bookId.value);
  }

  String _budgetName(String name) {
    final normalized = name.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(name, 'name', '预算名称不能为空');
    }
    if (normalized.length > 40) {
      throw ArgumentError.value(name, 'name', '预算名称不能超过 40 个字符');
    }
    return normalized;
  }

  Future<String> createCategory({
    required String name,
    required String type,
    String? parentCategoryId,
  }) async {
    _validateCategoryType(type);
    final normalizedName = _normalizeCategoryName(name);
    final accounts = await _repo.listAccounts(bookId.value);
    _validateCategoryParent(
      parentCategoryId: parentCategoryId,
      categoryType: type,
      accounts: accounts,
    );
    await _ensureUniqueCategoryName(
      name: normalizedName,
      type: type,
      accounts: accounts,
    );
    final id = accountId(bookId.value, _repo.newId());
    await _repo.createLocalAccount(
      id: id,
      bookId: bookId.value,
      name: normalizedName,
      type: type,
      parentAccountId: parentCategoryId,
    );
    return id;
  }

  Future<void> renameCategory({
    required String categoryId,
    required String name,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    Account? category;
    for (final account in accounts) {
      if (account.id == categoryId) {
        category = account;
        break;
      }
    }
    if (category == null ||
        (category.type != 'expense' && category.type != 'income')) {
      throw CategoryValidationException(L10n.current.categoryNotFound);
    }

    await updateCategory(
      categoryId: category.id,
      name: name,
      parentCategoryId: category.parentAccountId,
    );
  }

  Future<void> updateCategory({
    required String categoryId,
    required String name,
    required String? parentCategoryId,
  }) async {
    final accounts = await _repo.listAccounts(bookId.value);
    Account? category;
    for (final account in accounts) {
      if (account.id == categoryId) {
        category = account;
        break;
      }
    }
    if (category == null ||
        (category.type != 'expense' && category.type != 'income')) {
      throw CategoryValidationException(L10n.current.categoryNotFound);
    }

    _validateCategoryParent(
      parentCategoryId: parentCategoryId,
      categoryType: category.type,
      categoryId: category.id,
      accounts: accounts,
    );
    if (parentCategoryId != null &&
        accounts.any((account) => account.parentAccountId == category!.id)) {
      throw CategoryValidationException(
          L10n.current.cannotNestRootWithChildren);
    }

    final normalizedName = _normalizeCategoryName(name);
    await _ensureUniqueCategoryName(
      name: normalizedName,
      type: category.type,
      excludingId: category.id,
      accounts: accounts,
    );
    await _repo.updateLocalCategory(
      id: category.id,
      name: normalizedName,
      parentAccountId: parentCategoryId,
    );
  }

  String _normalizeCategoryName(String name) {
    final normalized = name.trim();
    if (normalized.isEmpty) {
      throw CategoryValidationException(L10n.current.enterCategoryName);
    }
    if (normalized.length > 24) {
      throw CategoryValidationException(L10n.current.categoryNameTooLong);
    }
    return normalized;
  }

  void _validateCategoryType(String type) {
    if (type != 'expense' && type != 'income') {
      throw CategoryValidationException(L10n.current.invalidCategoryType);
    }
  }

  void _validateCategoryParent({
    required String? parentCategoryId,
    required String categoryType,
    required List<Account> accounts,
    String? categoryId,
  }) {
    if (parentCategoryId == null) return;
    if (parentCategoryId == categoryId) {
      throw CategoryValidationException(L10n.current.categoryCannotBeOwnParent);
    }

    Account? parent;
    for (final account in accounts) {
      if (account.id == parentCategoryId) {
        parent = account;
        break;
      }
    }
    if (parent == null ||
        parent.type != categoryType ||
        (parent.type != 'expense' && parent.type != 'income')) {
      throw CategoryValidationException(L10n.current.chooseSameTypeParent);
    }
    if (parent.parentAccountId != null) {
      throw CategoryValidationException(L10n.current.categoryMaxTwoLevels);
    }
  }

  Future<void> _ensureUniqueCategoryName({
    required String name,
    required String type,
    String? excludingId,
    List<Account>? accounts,
  }) async {
    final existing = accounts ?? await _repo.listAccounts(bookId.value);
    final normalizedName = _categoryComparisonKey(name);
    final duplicate = existing.any(
      (account) =>
          account.type == type &&
          account.id != excludingId &&
          _categoryComparisonKey(account.name) == normalizedName,
    );
    if (duplicate) {
      throw CategoryValidationException(L10n.current.duplicateCategoryName);
    }
  }

  String _categoryComparisonKey(String name) {
    return defaultCategoryComparisonKey(name);
  }

  /// Posts a ledger transaction from a notification that the parser
  /// could not classify automatically. The user fills in the amount and
  /// (optionally) the merchant so the entry still ends up in the ledger.
  ///
  /// Uses a separate `source` namespace (`auto_ledger_rescue`) and a
  /// prefixed `clientEventId` so the post never collides with a future
  /// successful parse of the same notification. The transaction lands in
  /// the default "Other" category for its direction so the domain rules
  /// (which require matching account types) stay happy.
  ///
  /// Calling [rescueUnparsedEvent] twice with the same
  /// [unparsedEventId] is idempotent: the second call resolves to a
  /// no-op (the SQLite UNIQUE constraint on `pending_mutations.mutation_id`
  /// is treated as "already posted").
  Future<void> rescueUnparsedEvent({
    required String direction,
    required BigInt amountMinor,
    required String? merchant,
    required String? note,
    required DateTime occurredAt,
    required String platform,
    required String reasonTag,
    required String unparsedEventId,
    String? categoryAccountId,
    String? incomeAccountId,
  }) async {
    if (amountMinor <= BigInt.zero) {
      throw const FormatException('Amount must be positive');
    }
    final funding = accountKeyBank(bookId.value);

    final descriptionParts = <String>[
      switch (platform) {
        'wechat' => '微信支付',
        'alipay' => '支付宝',
        _ => platform,
      },
      if (merchant != null && merchant.trim().isNotEmpty) merchant.trim(),
      if (note != null && note.trim().isNotEmpty) note.trim(),
    ];
    final description = descriptionParts.join(' · ');
    final clientEventId = 'rescue:$unparsedEventId';
    final fingerprint =
        'rescue:${bookId.value}:$reasonTag:$amountMinor:$occurredAt';

    try {
      if (direction == 'income') {
        await createIncome(
          incomeAccountId:
              incomeAccountId ?? accountKeyOtherIncome(bookId.value),
          depositAccountId: funding,
          amountMinor: amountMinor,
          description: description,
          occurredAt: occurredAt,
          source: 'auto_ledger_rescue',
          clientEventId: clientEventId,
          sourceEventFingerprint: fingerprint,
        );
      } else {
        await createExpense(
          expenseAccountId:
              categoryAccountId ?? accountKeyOtherExpense(bookId.value),
          fundingAccountId: funding,
          amountMinor: amountMinor,
          description: description,
          occurredAt: occurredAt,
          source: 'auto_ledger_rescue',
          clientEventId: clientEventId,
          sourceEventFingerprint: fingerprint,
        );
      }
    } on Object catch (error) {
      // Treat the mutation UNIQUE violation as "already posted" so
      // retries are safe. Anything else still propagates so the UI can
      // surface a real error.
      if (_isUniqueViolation(error)) return;
      rethrow;
    }
  }

  /// Whether the throwable is a SQLite UNIQUE constraint violation
  /// (either thrown directly by sqlite3 or wrapped by drift).
  bool _isUniqueViolation(Object error) {
    final message = error.toString();
    return message.contains('UNIQUE constraint failed') ||
        message.contains('constraint failed');
  }

  domain.Account _asDomain(Account row) {
    return domain.Account(
      id: domain.AccountId(row.id),
      bookId: domain.BookId(row.bookId),
      name: row.name,
      type: domain.AccountType.values.firstWhere((t) => t.name == row.type),
      currency: domain.CurrencyCode.parse(row.currencyCode),
    );
  }
}

class CategoryValidationException implements Exception {
  const CategoryValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AiResolvedTransactionUpdate {
  const AiResolvedTransactionUpdate({
    required this.current,
    required this.next,
  });

  final EditableTransaction current;
  final EditableTransaction next;
}
