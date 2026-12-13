import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ledger_domain/ledger_domain.dart' as domain;

import '../domain/default_categories.dart';
import '../domain/ids.dart';
import 'database.dart';

enum ConflictResolution { useRemote, keepLocal }

class DomainTransactionUpdate {
  const DomainTransactionUpdate({
    required this.transaction,
    required this.baseVersion,
    required this.mutationId,
  });

  final domain.LedgerTransaction transaction;
  final int baseVersion;
  final String mutationId;
}

class StaleTransactionException extends StateError {
  StaleTransactionException(super.message);
}

class AccountNameConflictException implements Exception {
  AccountNameConflictException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef DeviceIdLoader = Future<String> Function();

class LedgerRepository {
  LedgerRepository(
    this._db, {
    required DeviceIdLoader deviceIdLoader,
  }) : _deviceIdLoader = deviceIdLoader;

  final AppDatabase _db;
  final DeviceIdLoader _deviceIdLoader;
  static final _rfc3339Timestamp = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T'
    r'(\d{2}):(\d{2}):(\d{2})(?:\.\d+)?'
    r'(?:Z|[+-](\d{2}):(\d{2}))$',
  );
  Future<String>? _deviceId;
  var _seq = 0;

  Future<String> get deviceId => _deviceId ??= _deviceIdLoader();

  Future<void> seedIfEmpty() async {
    var books = await _db.select(_db.books).get();
    final currentDeviceId = await deviceId;
    if (books.isNotEmpty) {
      await _db.update(_db.syncStates).write(
            SyncStatesCompanion(deviceId: Value(currentDeviceId)),
          );
      await _db.update(_db.pendingMutations).write(
            PendingMutationsCompanion(deviceId: Value(currentDeviceId)),
          );
    } else {
      final bookId = defaultBookId;
      final now = DateTime.now().toUtc();
      await _db.into(_db.books).insert(
            BooksCompanion.insert(
              id: bookId,
              name: 'Personal',
              currencyCode: 'CNY',
              createdAt: now,
            ),
          );
      await _ensureDefaultBookAccounts(bookId);
      await _db.into(_db.syncStates).insert(
            SyncStatesCompanion.insert(
              bookId: bookId,
              deviceId: currentDeviceId,
              updatedAt: now,
            ),
          );
      books = await _db.select(_db.books).get();
    }

    for (final book in books) {
      await _ensureDefaultBookAccounts(book.id);
      final state = await syncState(book.id);
      if (state == null) {
        await _db.into(_db.syncStates).insert(
              SyncStatesCompanion.insert(
                bookId: book.id,
                deviceId: currentDeviceId,
                updatedAt: DateTime.now().toUtc(),
              ),
            );
      }
    }
  }

  Future<void> _ensureDefaultCategories(String bookId) async {
    for (final category in defaultCategoryDefinitions) {
      final parentKey = category.parentKey;
      await _insertAccountIfMissing(
        id: accountId(bookId, category.key),
        bookId: bookId,
        name: category.name,
        type: category.type,
        parentAccountId:
            parentKey == null ? null : accountId(bookId, parentKey),
      );
    }
  }

  Future<void> _insertAccountIfMissing({
    required String id,
    required String bookId,
    required String name,
    required String type,
    String? parentAccountId,
  }) {
    return _db.into(_db.accounts).insert(
          AccountsCompanion.insert(
            id: id,
            bookId: bookId,
            name: name,
            type: type,
            currencyCode: 'CNY',
            parentAccountId: Value(parentAccountId),
            archivedAt: const Value(null),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  Future<List<Book>> listBooks() {
    return (_db.select(_db.books)
          ..orderBy([(book) => OrderingTerm.asc(book.createdAt)]))
        .get();
  }

  Future<Book> createBook({
    required String name,
    String currencyCode = 'CNY',
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) throw ArgumentError.value(name, 'name');
    if (normalizedName.length > 40) {
      throw ArgumentError.value(name, 'name', '账本名称不能超过 40 个字符');
    }
    final bookId = newId();
    final now = DateTime.now().toUtc();
    await _db.transaction(() async {
      await _db.into(_db.books).insert(
            BooksCompanion.insert(
              id: bookId,
              name: normalizedName,
              currencyCode: currencyCode,
              createdAt: now,
            ),
          );
      await _ensureDefaultBookAccounts(bookId);
      await _db.into(_db.syncStates).insert(
            SyncStatesCompanion.insert(
              bookId: bookId,
              deviceId: await deviceId,
              updatedAt: now,
            ),
          );
    });
    return (await (_db.select(_db.books)..where((b) => b.id.equals(bookId)))
        .getSingle());
  }

  Future<void> _ensureDefaultBookAccounts(String bookId) async {
    await _insertAccountIfMissing(
      id: accountKeyCash(bookId),
      bookId: bookId,
      name: 'Cash',
      type: 'asset',
    );
    await _insertAccountIfMissing(
      id: accountKeyBank(bookId),
      bookId: bookId,
      name: 'Bank',
      type: 'asset',
    );
    await _ensureDefaultCategories(bookId);
  }

  Future<List<Account>> listAccounts(
    String bookId, {
    bool includeArchived = false,
  }) {
    final query = _db.select(_db.accounts)
      ..where((t) => t.bookId.equals(bookId));
    if (!includeArchived) {
      query.where((table) => table.archivedAt.isNull());
    }
    return query.get();
  }

  Future<List<Account>> listCategories(
    String bookId,
    String type, {
    bool includeArchived = false,
  }) {
    final query = _db.select(_db.accounts)
      ..where(
        (table) => table.bookId.equals(bookId) & table.type.equals(type),
      )
      ..orderBy([(table) => OrderingTerm.asc(table.name)]);
    if (!includeArchived) {
      query.where((table) => table.archivedAt.isNull());
    }
    return query.get();
  }

  Future<void> upsertAccount({
    required String id,
    required String bookId,
    required String name,
    required String type,
    String? parentAccountId,
    DateTime? archivedAt,
  }) {
    return _db.into(_db.accounts).insertOnConflictUpdate(
          AccountsCompanion.insert(
            id: id,
            bookId: bookId,
            name: name,
            type: type,
            currencyCode: 'CNY',
            parentAccountId: Value(parentAccountId),
            archivedAt: Value(archivedAt),
          ),
        );
  }

  Future<void> createLocalAccount({
    required String id,
    required String bookId,
    required String name,
    required String type,
    String currencyCode = 'CNY',
    String? parentAccountId,
  }) async {
    final currentDeviceId = await deviceId;
    final createdAt = DateTime.now().toUtc();
    await _db.transaction(() async {
      await _ensureUniqueAccountName(
        bookId: bookId,
        type: type,
        name: name,
      );
      await _db.into(_db.accounts).insert(
            AccountsCompanion.insert(
              id: id,
              bookId: bookId,
              name: name,
              type: type,
              currencyCode: currencyCode,
              parentAccountId: Value(parentAccountId),
              archivedAt: const Value(null),
            ),
          );
      await _queueAccountMutation(
        mutationId: newId(),
        bookId: bookId,
        deviceId: currentDeviceId,
        entityId: id,
        operation: 'create',
        name: name,
        type: type,
        currencyCode: currencyCode,
        parentAccountId: parentAccountId,
        archived: false,
        createdAt: createdAt,
      );
    });
  }

  Future<void> renameLocalAccount({
    required String id,
    required String name,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final account = await (_db.select(_db.accounts)
            ..where((table) => table.id.equals(id)))
          .getSingleOrNull();
      if (account == null) throw StateError('account not found');

      await _ensureUniqueAccountName(
        bookId: account.bookId,
        type: account.type,
        name: name,
        excludingId: account.id,
      );
      await (_db.update(_db.accounts)..where((table) => table.id.equals(id)))
          .write(AccountsCompanion(name: Value(name)));
      await _queueAccountMutation(
        mutationId: newId(),
        bookId: account.bookId,
        deviceId: currentDeviceId,
        entityId: account.id,
        operation: 'update',
        name: name,
        type: account.type,
        currencyCode: account.currencyCode,
        parentAccountId: account.parentAccountId,
        archived: account.archivedAt != null,
        createdAt: DateTime.now().toUtc(),
      );
    });
  }

  Future<void> updateLocalCategory({
    required String id,
    required String name,
    required String? parentAccountId,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final account = await (_db.select(_db.accounts)
            ..where((table) => table.id.equals(id)))
          .getSingleOrNull();
      if (account == null) throw StateError('account not found');

      await _ensureUniqueAccountName(
        bookId: account.bookId,
        type: account.type,
        name: name,
        excludingId: account.id,
      );
      await (_db.update(_db.accounts)..where((table) => table.id.equals(id)))
          .write(
        AccountsCompanion(
          name: Value(name),
          parentAccountId: Value(parentAccountId),
        ),
      );
      await _queueAccountMutation(
        mutationId: newId(),
        bookId: account.bookId,
        deviceId: currentDeviceId,
        entityId: account.id,
        operation: 'update',
        name: name,
        type: account.type,
        currencyCode: account.currencyCode,
        parentAccountId: parentAccountId,
        archived: account.archivedAt != null,
        createdAt: DateTime.now().toUtc(),
      );
    });
  }

  Future<void> archiveLocalAccount(
    String id, {
    bool archived = true,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final account = await (_db.select(_db.accounts)
            ..where((table) => table.id.equals(id)))
          .getSingleOrNull();
      if (account == null) throw StateError('account not found');
      if ((account.archivedAt != null) == archived) return;

      await (_db.update(_db.accounts)..where((table) => table.id.equals(id)))
          .write(
        AccountsCompanion(
          archivedAt: Value(archived ? DateTime.now().toUtc() : null),
        ),
      );
      await _queueAccountMutation(
        mutationId: newId(),
        bookId: account.bookId,
        deviceId: currentDeviceId,
        entityId: account.id,
        operation: 'update',
        name: account.name,
        type: account.type,
        currencyCode: account.currencyCode,
        parentAccountId: account.parentAccountId,
        archived: archived,
        createdAt: DateTime.now().toUtc(),
      );
    });
  }

  Future<void> deleteLocalAccount(String id) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final account = await (_db.select(_db.accounts)
            ..where((table) => table.id.equals(id)))
          .getSingleOrNull();
      if (account == null) throw StateError('account not found');
      if (await _accountHasReferences(id)) {
        throw StateError('account is still referenced');
      }
      await (_db.delete(_db.accounts)..where((table) => table.id.equals(id)))
          .go();
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: newId(),
              bookId: account.bookId,
              deviceId: currentDeviceId,
              entityType: 'account',
              entityId: account.id,
              operation: 'delete',
              baseVersion: 0,
              payloadJson: jsonEncode({
                'name': account.name,
                'accountType': account.type,
                'currency': account.currencyCode,
                'parentAccountId': account.parentAccountId,
              }),
              createdAt: DateTime.now().toUtc(),
            ),
          );
    });
  }

  Future<void> mergeLocalAccount(String sourceId, String targetId) async {
    if (sourceId == targetId) {
      throw StateError('cannot merge an account into itself');
    }
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final source = await (_db.select(_db.accounts)
            ..where((table) => table.id.equals(sourceId)))
          .getSingleOrNull();
      final target = await (_db.select(_db.accounts)
            ..where((table) => table.id.equals(targetId)))
          .getSingleOrNull();
      if (source == null || target == null) {
        throw StateError('account not found');
      }
      if (source.bookId != target.bookId || source.type != target.type) {
        throw StateError('accounts must share a book and type');
      }
      if (target.parentAccountId == source.id) {
        throw StateError('cannot merge a parent into its child');
      }

      final affectedIds = (await (_db.select(_db.transactionEntries)
                ..where((table) => table.accountId.equals(source.id)))
              .get())
          .map((entry) => entry.transactionId)
          .toSet()
          .toList(growable: false);
      await (_db.update(_db.transactionEntries)
            ..where((table) => table.accountId.equals(source.id)))
          .write(TransactionEntriesCompanion(accountId: Value(target.id)));
      await _db.customStatement(
        '''
UPDATE local_budgets
SET category_account_id = ?
WHERE category_account_id = ?
''',
        [target.id, source.id],
      );
      await _db.customStatement(
        '''
UPDATE local_recurring_rules
SET category_account_id = ?
WHERE category_account_id = ?
''',
        [target.id, source.id],
      );
      await _db.customStatement(
        '''
UPDATE local_recurring_rules
SET account_id = ?
WHERE account_id = ?
''',
        [target.id, source.id],
      );
      await (_db.update(_db.accounts)
            ..where((table) => table.parentAccountId.equals(source.id)))
          .write(AccountsCompanion(parentAccountId: Value(target.id)));

      await (_db.update(_db.accounts)
            ..where((table) => table.id.equals(source.id)))
          .write(
        AccountsCompanion(archivedAt: Value(DateTime.now().toUtc())),
      );
      await _queueAccountMutation(
        mutationId: newId(),
        bookId: source.bookId,
        deviceId: currentDeviceId,
        entityId: source.id,
        operation: 'update',
        name: source.name,
        type: source.type,
        currencyCode: source.currencyCode,
        parentAccountId: source.parentAccountId,
        archived: true,
        createdAt: DateTime.now().toUtc(),
      );
      for (final transactionId in affectedIds) {
        final transaction = await (_db.select(_db.transactions)
              ..where((table) => table.id.equals(transactionId)))
            .getSingleOrNull();
        if (transaction == null) continue;
        final entries = await (_db.select(_db.transactionEntries)
              ..where((entry) => entry.transactionId.equals(transactionId))
              ..orderBy([(entry) => OrderingTerm.asc(entry.entryIndex)]))
            .get();
        final nextVersion = transaction.version + 1;
        await (_db.update(_db.transactions)
              ..where((table) => table.id.equals(transactionId)))
            .write(TransactionsCompanion(version: Value(nextVersion)));
        await _db.into(_db.pendingMutations).insert(
              PendingMutationsCompanion.insert(
                mutationId: newId(),
                bookId: transaction.bookId,
                deviceId: currentDeviceId,
                entityType: 'transaction',
                entityId: transactionId,
                operation: 'update',
                baseVersion: transaction.version,
                payloadJson: _transactionPayloadJson(
                  description: transaction.description,
                  occurredAt: transaction.occurredAt,
                  source: transaction.source,
                  sourceEventFingerprint: transaction.sourceEventFingerprint,
                  entries: [
                    for (final entry in entries)
                      {
                        'accountId': entry.accountId,
                        'amountMinor': entry.amountMinor,
                        'currency': entry.currencyCode,
                      },
                  ],
                ),
                createdAt: DateTime.now().toUtc(),
              ),
            );
      }
    });
  }

  Future<bool> _accountHasReferences(String accountId) async {
    final entry = await (_db.select(_db.transactionEntries)
          ..where((table) => table.accountId.equals(accountId))
          ..limit(1))
        .getSingleOrNull();
    if (entry != null) return true;

    final child = await (_db.select(_db.accounts)
          ..where((table) => table.parentAccountId.equals(accountId))
          ..limit(1))
        .getSingleOrNull();
    if (child != null) return true;

    final budget = await _db.customSelect(
      'SELECT 1 FROM local_budgets WHERE category_account_id = ? LIMIT 1',
      variables: [Variable<String>(accountId)],
      readsFrom: {},
    ).getSingleOrNull();
    if (budget != null) return true;

    final recurring = await _db.customSelect(
      '''
SELECT 1 FROM local_recurring_rules
WHERE category_account_id = ? OR account_id = ?
LIMIT 1
''',
      variables: [Variable<String>(accountId), Variable<String>(accountId)],
      readsFrom: {},
    ).getSingleOrNull();
    return recurring != null;
  }

  Future<void> _ensureUniqueAccountName({
    required String bookId,
    required String type,
    required String name,
    String? excludingId,
  }) async {
    final comparisonKey = _accountComparisonKey(name);
    final existing = await (_db.select(_db.accounts)
          ..where(
            (table) => table.bookId.equals(bookId) & table.type.equals(type),
          ))
        .get();
    final duplicate = existing.any(
      (account) =>
          account.id != excludingId &&
          _accountComparisonKey(account.name) == comparisonKey,
    );
    if (duplicate) {
      throw AccountNameConflictException(
        '账户名称“${name.trim()}”已存在',
      );
    }
  }

  String _accountComparisonKey(String name) => name.trim().toLowerCase();

  Future<void> _queueAccountMutation({
    required String mutationId,
    required String bookId,
    required String deviceId,
    required String entityId,
    required String operation,
    required String name,
    required String type,
    required String currencyCode,
    required String? parentAccountId,
    required bool archived,
    required DateTime createdAt,
  }) {
    return _db.into(_db.pendingMutations).insert(
          PendingMutationsCompanion.insert(
            mutationId: mutationId,
            bookId: bookId,
            deviceId: deviceId,
            entityType: 'account',
            entityId: entityId,
            operation: operation,
            baseVersion: 0,
            payloadJson: jsonEncode({
              'name': name,
              'accountType': type,
              'currency': currencyCode,
              'parentAccountId': parentAccountId,
              if (archived) 'archived': true,
            }),
            createdAt: createdAt,
          ),
        );
  }

  Future<void> applyRemoteAccountUpsert({
    required String entityId,
    required String bookId,
    required Map<String, dynamic> payload,
  }) {
    final parentAccountId = payload.containsKey('parentAccountId')
        ? Value(payload['parentAccountId'] as String?)
        : const Value<String?>.absent();
    final archivedAt = payload.containsKey('archived')
        ? Value<DateTime?>(
            payload['archived'] == true ? DateTime.now().toUtc() : null,
          )
        : const Value<DateTime?>.absent();
    return _db.into(_db.accounts).insertOnConflictUpdate(
          AccountsCompanion.insert(
            id: entityId,
            bookId: bookId,
            name: payload['name'] as String,
            type: payload['accountType'] as String,
            currencyCode: payload['currency'] as String? ?? 'CNY',
            parentAccountId: parentAccountId,
            archivedAt: archivedAt,
          ),
        );
  }

  Future<List<TransactionSummary>> watchSummariesSync(
    String bookId, {
    DateTime? monthStart,
    DateTime? monthEnd,
  }) async {
    final accounts = await listAccounts(bookId, includeArchived: true);
    final accountsById = {for (final account in accounts) account.id: account};
    final query = _db.select(_db.transactions)
      ..where((t) => t.bookId.equals(bookId) & t.deletedAt.isNull());
    if (monthStart != null) {
      query.where((t) => t.occurredAt.isBiggerOrEqualValue(monthStart));
    }
    if (monthEnd != null) {
      query.where((t) => t.occurredAt.isSmallerThanValue(monthEnd));
    }
    query.orderBy([(t) => OrderingTerm.desc(t.occurredAt)]);
    final txs = await query.get();
    return _summarizeTransactions(txs, accountsById);
  }

  Future<List<TransactionSummary>> listTransactionSummaries(
    String bookId, {
    DateTime? start,
    DateTime? end,
    String? keyword,
    int? limit,
  }) async {
    if (limit != null && limit < 0) {
      throw ArgumentError.value(limit, 'limit', 'limit must not be negative');
    }
    final query = _db.select(_db.transactions)
      ..where(
        (t) => _summaryFilter(
          t,
          bookId: bookId,
          start: start,
          end: end,
          keyword: keyword,
        ),
      )
      ..orderBy([
        (t) => OrderingTerm.desc(t.occurredAt),
        (t) => OrderingTerm.desc(t.id),
      ]);
    if (limit != null) query.limit(limit);
    final txs = await query.get();
    if (txs.isEmpty) return const [];
    final accounts = await listAccounts(bookId, includeArchived: true);
    final accountsById = {for (final account in accounts) account.id: account};
    return _summarizeTransactions(txs, accountsById);
  }

  Future<int> countTransactionSummaries(
    String bookId, {
    DateTime? start,
    DateTime? end,
    String? keyword,
  }) async {
    final count = countAll();
    final query = _db.selectOnly(_db.transactions)
      ..addColumns([count])
      ..where(
        _summaryFilter(
          _db.transactions,
          bookId: bookId,
          start: start,
          end: end,
          keyword: keyword,
        ),
      );
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<List<TransactionSummary>> listDeletedTransactionSummaries(
    String bookId, {
    DateTime? start,
    DateTime? end,
    String? keyword,
    int? limit,
  }) async {
    if (limit != null && limit < 0) {
      throw ArgumentError.value(limit, 'limit', 'limit must not be negative');
    }
    final query = _db.select(_db.transactions)
      ..where(
        (t) => _summaryFilter(
          t,
          bookId: bookId,
          start: start,
          end: end,
          keyword: keyword,
          deletedOnly: true,
        ),
      )
      ..orderBy([
        (t) => OrderingTerm.desc(t.occurredAt),
        (t) => OrderingTerm.desc(t.id),
      ]);
    if (limit != null) query.limit(limit);
    final txs = await query.get();
    if (txs.isEmpty) return const [];
    final accounts = await listAccounts(bookId, includeArchived: true);
    final accountsById = {for (final account in accounts) account.id: account};
    return _summarizeTransactions(txs, accountsById);
  }

  Expression<bool> _summaryFilter(
    $TransactionsTable table, {
    required String bookId,
    DateTime? start,
    DateTime? end,
    String? keyword,
    bool deletedOnly = false,
  }) {
    var filter = table.bookId.equals(bookId) &
        (deletedOnly ? table.deletedAt.isNotNull() : table.deletedAt.isNull());
    if (start != null) {
      filter = filter & table.occurredAt.isBiggerOrEqualValue(start);
    }
    if (end != null) {
      filter = filter & table.occurredAt.isSmallerThanValue(end);
    }
    final normalizedKeyword = keyword?.trim();
    if (normalizedKeyword != null && normalizedKeyword.isNotEmpty) {
      filter = filter & _keywordFilter(normalizedKeyword);
    }
    return filter;
  }

  Expression<bool> _keywordFilter(String keyword) {
    final pattern = '%${_escapeLikePattern(keyword.toLowerCase())}%';
    final accountMatch = existsQuery(
      _db.selectOnly(_db.transactionEntries)
        ..addColumns([_db.transactionEntries.id])
        ..join([
          innerJoin(
            _db.accounts,
            _db.accounts.id.equalsExp(_db.transactionEntries.accountId),
          ),
        ])
        ..where(
          _db.transactionEntries.transactionId.equalsExp(_db.transactions.id) &
              _db.accounts.name.lower().like(pattern, escapeChar: r'\'),
        ),
    );
    return _db.transactions.description
            .lower()
            .like(pattern, escapeChar: r'\') |
        accountMatch;
  }

  String _escapeLikePattern(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  Future<List<TransactionSummary>> _summarizeTransactions(
    List<Transaction> txs,
    Map<String, Account> accountsById,
  ) async {
    if (txs.isEmpty) return const [];
    final entries = await (_db.select(_db.transactionEntries)
          ..where(
            (entry) =>
                entry.transactionId.isIn(txs.map((tx) => tx.id).toList()),
          )
          ..orderBy([(entry) => OrderingTerm.asc(entry.entryIndex)]))
        .get();
    final entriesByTransaction = <String, List<TransactionEntry>>{};
    for (final entry in entries) {
      (entriesByTransaction[entry.transactionId] ??= []).add(entry);
    }
    return [
      for (final tx in txs)
        _toTransactionSummary(
          tx,
          entriesByTransaction[tx.id] ?? const [],
          accountsById,
        ),
    ];
  }

  TransactionSummary _toTransactionSummary(
    Transaction tx,
    List<TransactionEntry> entries,
    Map<String, Account> accountsById,
  ) {
    final details = tx.source == 'ai_adjustment'
        ? _TransactionDetails(
            kind: TransactionSummaryKind.adjustment,
            amountMinor: entries.fold<BigInt>(
                  BigInt.zero,
                  (total, entry) =>
                      total + BigInt.parse(entry.amountMinor).abs(),
                ) ~/
                BigInt.from(2),
            categoryName: null,
            accountName: _firstAccountName(entries, accountsById),
          )
        : _summarizeTransaction(entries, accountsById);
    return TransactionSummary(
      id: tx.id,
      occurredAt: tx.occurredAt,
      description: tx.description,
      entryCount: entries.length,
      version: tx.version,
      kind: details.kind,
      amountMinor: details.amountMinor,
      categoryName: details.categoryName,
      accountName: details.accountName,
      categoryAccountId: details.categoryAccountId,
      accountId: details.accountId,
      toAccountId: details.toAccountId,
      source: tx.source,
    );
  }

  _TransactionDetails _summarizeTransaction(
    List<TransactionEntry> entries,
    Map<String, Account> accountsById,
  ) {
    final expenseEntries = entries
        .where((entry) => accountsById[entry.accountId]?.type == 'expense')
        .toList();
    final incomeEntries = entries
        .where((entry) => accountsById[entry.accountId]?.type == 'income')
        .toList();
    final balanceEntries = entries.where((entry) {
      final type = accountsById[entry.accountId]?.type;
      return type == 'asset' || type == 'liability';
    }).toList();

    if (expenseEntries.isNotEmpty) {
      return _TransactionDetails(
        kind: TransactionSummaryKind.expense,
        amountMinor: _absoluteTotal(expenseEntries),
        categoryName: _joinedAccountNames(expenseEntries, accountsById),
        accountName: _firstAccountName(balanceEntries, accountsById),
        categoryAccountId:
            expenseEntries.isEmpty ? null : expenseEntries.first.accountId,
        accountId:
            balanceEntries.isEmpty ? null : balanceEntries.first.accountId,
      );
    }
    if (incomeEntries.isNotEmpty) {
      return _TransactionDetails(
        kind: TransactionSummaryKind.income,
        amountMinor: _absoluteTotal(incomeEntries),
        categoryName: _joinedAccountNames(incomeEntries, accountsById),
        accountName: _firstAccountName(balanceEntries, accountsById),
        categoryAccountId:
            incomeEntries.isEmpty ? null : incomeEntries.first.accountId,
        accountId:
            balanceEntries.isEmpty ? null : balanceEntries.first.accountId,
      );
    }
    if (balanceEntries.length >= 2) {
      final ordered = [...balanceEntries]
        ..sort((a, b) => BigInt.parse(a.amountMinor).compareTo(
              BigInt.parse(b.amountMinor),
            ));
      return _TransactionDetails(
        kind: TransactionSummaryKind.transfer,
        amountMinor: BigInt.parse(ordered.first.amountMinor).abs(),
        categoryName: 'Transfer',
        accountName: ordered
            .map((entry) => accountsById[entry.accountId]?.name)
            .whereType<String>()
            .join(' -> '),
        accountId: ordered.first.accountId,
        toAccountId: ordered.last.accountId,
      );
    }
    return _TransactionDetails(
      kind: TransactionSummaryKind.adjustment,
      amountMinor: _absoluteTotal(entries),
      categoryName: null,
      accountName: _firstAccountName(entries, accountsById),
    );
  }

  BigInt _absoluteTotal(List<TransactionEntry> entries) {
    return entries
        .fold<BigInt>(
          BigInt.zero,
          (total, entry) => total + BigInt.parse(entry.amountMinor),
        )
        .abs();
  }

  bool _isCanonicalAiEditable(
    List<TransactionEntry> entries,
    Map<String, Account> accountsById,
    TransactionSummaryKind kind,
  ) {
    if (entries.length != 2) return false;
    final first = BigInt.parse(entries[0].amountMinor);
    final second = BigInt.parse(entries[1].amountMinor);
    if (first + second != BigInt.zero) return false;
    final firstType = accountsById[entries[0].accountId]?.type;
    final secondType = accountsById[entries[1].accountId]?.type;
    bool isBalance(String? type) => type == 'asset' || type == 'liability';
    return switch (kind) {
      TransactionSummaryKind.expense => firstType == 'expense' &&
              isBalance(secondType) &&
              first > BigInt.zero &&
              second < BigInt.zero ||
          secondType == 'expense' &&
              isBalance(firstType) &&
              second > BigInt.zero &&
              first < BigInt.zero,
      TransactionSummaryKind.income => firstType == 'income' &&
              isBalance(secondType) &&
              first < BigInt.zero &&
              second > BigInt.zero ||
          secondType == 'income' &&
              isBalance(firstType) &&
              second < BigInt.zero &&
              first > BigInt.zero,
      TransactionSummaryKind.transfer => isBalance(firstType) &&
          isBalance(secondType) &&
          first.sign != second.sign,
      TransactionSummaryKind.adjustment => false,
    };
  }

  String? _joinedAccountNames(
    List<TransactionEntry> entries,
    Map<String, Account> accountsById,
  ) {
    final names = entries
        .map((entry) => accountsById[entry.accountId]?.name)
        .whereType<String>()
        .toSet();
    return names.isEmpty ? null : names.join(' + ');
  }

  String? _firstAccountName(
    List<TransactionEntry> entries,
    Map<String, Account> accountsById,
  ) {
    for (final entry in entries) {
      final name = accountsById[entry.accountId]?.name;
      if (name != null) return name;
    }
    return null;
  }

  Stream<List<TransactionSummary>> watchSummaries(String bookId) {
    return (_db.select(_db.transactions)..where((t) => t.bookId.equals(bookId)))
        .watch()
        .asyncMap((_) => watchSummariesSync(bookId));
  }

  Future<EditableTransaction?> getEditableTransaction({
    required String bookId,
    required String transactionId,
    bool includeDeleted = false,
  }) async {
    final tx = await (_db.select(_db.transactions)
          ..where(
            (table) =>
                table.id.equals(transactionId) & table.bookId.equals(bookId),
          ))
        .getSingleOrNull();
    if (tx == null || (!includeDeleted && tx.deletedAt != null)) return null;

    final accounts = await listAccounts(bookId, includeArchived: true);
    final accountsById = {for (final account in accounts) account.id: account};
    final entries = await (_db.select(_db.transactionEntries)
          ..where((entry) => entry.transactionId.equals(transactionId)))
        .get();
    final details = _summarizeTransaction(entries, accountsById);
    return EditableTransaction(
      id: tx.id,
      bookId: tx.bookId,
      version: tx.version,
      occurredAt: tx.occurredAt,
      kind: details.kind,
      amountMinor: details.amountMinor,
      entryCount: entries.length,
      isAiEditable: _isCanonicalAiEditable(
        entries,
        accountsById,
        details.kind,
      ),
      description: tx.description,
      categoryAccountId: details.categoryAccountId,
      accountId: details.accountId,
      toAccountId: details.toAccountId,
      categoryName: details.categoryName,
      accountName: details.accountName,
      toAccountName: details.kind == TransactionSummaryKind.transfer
          ? accountsById[details.toAccountId]?.name
          : null,
      source: tx.source,
      sourceEventFingerprint: tx.sourceEventFingerprint,
      deletedAt: tx.deletedAt,
    );
  }

  Future<List<EditableTransaction>> getEditableTransactions({
    required String bookId,
    required List<String> transactionIds,
    bool includeDeleted = false,
  }) async {
    if (transactionIds.isEmpty) return const [];
    final txs = await (_db.select(_db.transactions)
          ..where(
            (table) =>
                table.bookId.equals(bookId) &
                table.id.isIn(transactionIds) &
                (includeDeleted
                    ? const Constant(true)
                    : table.deletedAt.isNull()),
          ))
        .get();
    if (txs.isEmpty) return const [];
    final accounts = await listAccounts(bookId, includeArchived: true);
    final accountsById = {for (final account in accounts) account.id: account};
    final entries = await (_db.select(_db.transactionEntries)
          ..where(
            (entry) => entry.transactionId.isIn(
              txs.map((transaction) => transaction.id).toList(),
            ),
          )
          ..orderBy([(entry) => OrderingTerm.asc(entry.entryIndex)]))
        .get();
    final byTransaction = <String, List<TransactionEntry>>{};
    for (final entry in entries) {
      (byTransaction[entry.transactionId] ??= []).add(entry);
    }
    final byId = <String, EditableTransaction>{};
    for (final tx in txs) {
      final txEntries = byTransaction[tx.id] ?? const <TransactionEntry>[];
      final details = _summarizeTransaction(txEntries, accountsById);
      byId[tx.id] = EditableTransaction(
        id: tx.id,
        bookId: tx.bookId,
        version: tx.version,
        occurredAt: tx.occurredAt,
        kind: details.kind,
        amountMinor: details.amountMinor,
        entryCount: txEntries.length,
        isAiEditable: _isCanonicalAiEditable(
          txEntries,
          accountsById,
          details.kind,
        ),
        description: tx.description,
        categoryAccountId: details.categoryAccountId,
        accountId: details.accountId,
        toAccountId: details.toAccountId,
        categoryName: details.categoryName,
        accountName: details.accountName,
        toAccountName: details.kind == TransactionSummaryKind.transfer
            ? accountsById[details.toAccountId]?.name
            : null,
        source: tx.source,
        sourceEventFingerprint: tx.sourceEventFingerprint,
        deletedAt: tx.deletedAt,
      );
    }
    return [
      for (final id in transactionIds)
        if (byId[id] case final transaction?) transaction,
    ];
  }

  Future<EditableTransaction?> findTransactionBySourceEventFingerprint(
    String bookId,
    String fingerprint, {
    bool includeDeleted = true,
  }) async {
    final query = _db.select(_db.transactions)
      ..where(
        (table) =>
            table.bookId.equals(bookId) &
            table.sourceEventFingerprint.equals(fingerprint),
      )
      ..limit(1);
    if (!includeDeleted) {
      query.where((table) => table.deletedAt.isNull());
    }
    final tx = await query.getSingleOrNull();
    if (tx == null) return null;
    return getEditableTransaction(
      bookId: bookId,
      transactionId: tx.id,
      includeDeleted: includeDeleted,
    );
  }

  Future<BigInt> accountBalance(String accountId) async {
    final entries = await (_db.select(_db.transactionEntries)
          ..where((e) => e.accountId.equals(accountId)))
        .get();
    // Skip entries whose transaction is deleted.
    var sum = BigInt.zero;
    for (final e in entries) {
      final tx = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(e.transactionId)))
          .getSingleOrNull();
      if (tx == null || tx.deletedAt != null) continue;
      sum += BigInt.parse(e.amountMinor);
    }
    return sum;
  }

  Future<void> saveDomainTransaction(
    domain.LedgerTransaction tx, {
    required String mutationId,
    String? sourceEventFingerprint,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      await _db.into(_db.transactions).insert(
            TransactionsCompanion.insert(
              id: tx.id.value,
              bookId: tx.bookId.value,
              occurredAt: tx.occurredAt,
              description: Value(tx.description),
              version: Value(tx.version),
              createdAt: DateTime.now().toUtc(),
              source: Value(tx.source),
              sourceEventFingerprint: Value(
                sourceEventFingerprint ?? tx.sourceEventFingerprint,
              ),
            ),
          );
      for (final entry in tx.entries) {
        await _db.into(_db.transactionEntries).insert(
              TransactionEntriesCompanion.insert(
                id: entry.id.value,
                transactionId: entry.transactionId.value,
                accountId: entry.accountId.value,
                amountMinor: entry.amount.minorUnits.toString(),
                currencyCode: entry.amount.currency.value,
                entryIndex: entry.index,
              ),
            );
      }
      final payload = {
        'description': tx.description,
        'occurredAt': tx.occurredAt.toUtc().toIso8601String(),
        'source': tx.source,
        'sourceEventFingerprint':
            sourceEventFingerprint ?? tx.sourceEventFingerprint,
        'entries': tx.entries
            .map(
              (e) => {
                'accountId': e.accountId.value,
                'amountMinor': e.amount.minorUnits.toString(),
                'currency': e.amount.currency.value,
              },
            )
            .toList(),
      };
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: mutationId,
              bookId: tx.bookId.value,
              deviceId: currentDeviceId,
              entityType: 'transaction',
              entityId: tx.id.value,
              operation: 'create',
              baseVersion: 0,
              payloadJson: jsonEncode(payload),
              createdAt: DateTime.now().toUtc(),
            ),
          );
    });
  }

  Future<void> updateDomainTransaction(
    domain.LedgerTransaction tx, {
    required int baseVersion,
    required String mutationId,
  }) async {
    await applyDomainTransactionBatch([
      DomainTransactionUpdate(
        transaction: tx,
        baseVersion: baseVersion,
        mutationId: mutationId,
      ),
    ]);
  }

  Future<void> updateTransactionMetadataFromAi({
    required String transactionId,
    required String bookId,
    required int baseVersion,
    DateTime? occurredAt,
    String? description,
    bool updateDescription = false,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final current = await (_db.select(_db.transactions)
            ..where((table) => table.id.equals(transactionId)))
          .getSingleOrNull();
      if (current == null ||
          current.bookId != bookId ||
          current.deletedAt != null) {
        throw StaleTransactionException('transaction not found');
      }
      if (current.version != baseVersion) {
        throw StaleTransactionException(
          'transaction changed; refresh before editing',
        );
      }

      final nextOccurredAt = (occurredAt ?? current.occurredAt).toUtc();
      final nextDescription =
          updateDescription ? description : current.description;
      await (_db.update(_db.transactions)
            ..where((table) => table.id.equals(transactionId)))
          .write(
        TransactionsCompanion(
          occurredAt: Value(nextOccurredAt),
          description: Value(nextDescription),
          version: Value(current.version + 1),
        ),
      );

      final entries = await (_db.select(_db.transactionEntries)
            ..where((entry) => entry.transactionId.equals(transactionId))
            ..orderBy([(entry) => OrderingTerm.asc(entry.entryIndex)]))
          .get();
      final payloadJson = _transactionPayloadJson(
        description: nextDescription,
        occurredAt: nextOccurredAt,
        source: current.source,
        sourceEventFingerprint: current.sourceEventFingerprint,
        entries: [
          for (final entry in entries)
            {
              'accountId': entry.accountId,
              'amountMinor': entry.amountMinor,
              'currency': entry.currencyCode,
            },
        ],
      );
      await _queueOrMergeTransactionUpdate(
        mutationId: newId(),
        bookId: bookId,
        deviceId: currentDeviceId,
        transactionId: transactionId,
        baseVersion: baseVersion,
        payloadJson: payloadJson,
      );
    });
  }

  Future<void> applyDomainTransactionBatch(
    List<DomainTransactionUpdate> updates,
  ) async {
    if (updates.isEmpty) return;
    final ids = updates.map((update) => update.transaction.id.value).toSet();
    if (ids.length != updates.length) {
      throw ArgumentError('duplicate transaction update');
    }
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      for (final update in updates) {
        await _applyDomainTransactionUpdate(
          update,
          deviceId: currentDeviceId,
        );
      }
    });
  }

  Future<void> _applyDomainTransactionUpdate(
    DomainTransactionUpdate update, {
    required String deviceId,
  }) async {
    final tx = update.transaction;
    final current = await (_db.select(_db.transactions)
          ..where((t) => t.id.equals(tx.id.value)))
        .getSingleOrNull();
    if (current == null ||
        current.deletedAt != null ||
        current.bookId != tx.bookId.value) {
      throw StaleTransactionException('transaction not found');
    }
    if (current.version != update.baseVersion) {
      throw StaleTransactionException(
        'transaction changed; refresh before editing',
      );
    }

    final nextVersion = current.version + 1;
    await (_db.update(_db.transactions)..where((t) => t.id.equals(tx.id.value)))
        .write(
      TransactionsCompanion(
        occurredAt: Value(tx.occurredAt),
        description: Value(tx.description),
        version: Value(nextVersion),
        source: Value(tx.source ?? current.source),
        sourceEventFingerprint: Value(
          tx.sourceEventFingerprint ?? current.sourceEventFingerprint,
        ),
      ),
    );
    await (_db.delete(_db.transactionEntries)
          ..where((entry) => entry.transactionId.equals(tx.id.value)))
        .go();
    for (final entry in tx.entries) {
      await _db.into(_db.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: entry.id.value,
              transactionId: entry.transactionId.value,
              accountId: entry.accountId.value,
              amountMinor: entry.amount.minorUnits.toString(),
              currencyCode: entry.amount.currency.value,
              entryIndex: entry.index,
            ),
          );
    }
    final payloadJson = _transactionPayloadJson(
      description: tx.description,
      occurredAt: tx.occurredAt,
      source: tx.source ?? current.source,
      sourceEventFingerprint:
          tx.sourceEventFingerprint ?? current.sourceEventFingerprint,
      entries: [
        for (final entry in tx.entries)
          {
            'accountId': entry.accountId.value,
            'amountMinor': entry.amount.minorUnits.toString(),
            'currency': entry.amount.currency.value,
          },
      ],
    );
    await _queueOrMergeTransactionUpdate(
      mutationId: update.mutationId,
      bookId: tx.bookId.value,
      deviceId: deviceId,
      transactionId: tx.id.value,
      baseVersion: update.baseVersion,
      payloadJson: payloadJson,
    );
  }

  String _transactionPayloadJson({
    required String? description,
    required DateTime occurredAt,
    required String? source,
    required String? sourceEventFingerprint,
    required List<Map<String, Object?>> entries,
  }) {
    return jsonEncode({
      'description': description,
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      'source': source,
      'sourceEventFingerprint': sourceEventFingerprint,
      'entries': entries,
    });
  }

  Future<void> _queueOrMergeTransactionUpdate({
    required String mutationId,
    required String bookId,
    required String deviceId,
    required String transactionId,
    required int baseVersion,
    required String payloadJson,
  }) async {
    final pendingCreate = await (_db.select(_db.pendingMutations)
          ..where(
            (mutation) =>
                mutation.entityType.equals('transaction') &
                mutation.entityId.equals(transactionId) &
                mutation.operation.equals('create'),
          ))
        .getSingleOrNull();
    if (pendingCreate != null) {
      await (_db.update(_db.pendingMutations)
            ..where((mutation) =>
                mutation.mutationId.equals(pendingCreate.mutationId)))
          .write(PendingMutationsCompanion(payloadJson: Value(payloadJson)));
    } else {
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: mutationId,
              bookId: bookId,
              deviceId: deviceId,
              entityType: 'transaction',
              entityId: transactionId,
              operation: 'update',
              baseVersion: baseVersion,
              payloadJson: payloadJson,
              createdAt: DateTime.now().toUtc(),
            ),
          );
    }
  }

  Future<void> softDeleteTransaction(
    String txId,
    String bookId, {
    int? expectedVersion,
    String? mutationId,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final tx = await (_db.select(_db.transactions)
            ..where((t) => t.id.equals(txId) & t.bookId.equals(bookId)))
          .getSingleOrNull();
      if (tx == null || tx.deletedAt != null) {
        throw StaleTransactionException('transaction not found');
      }
      if (expectedVersion != null && tx.version != expectedVersion) {
        throw StaleTransactionException(
          'transaction changed; refresh before editing',
        );
      }
      await (_db.update(_db.transactions)..where((t) => t.id.equals(txId)))
          .write(
        TransactionsCompanion(
          deletedAt: Value(DateTime.now().toUtc()),
          version: Value(tx.version + 1),
        ),
      );
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: mutationId ?? newId(),
              bookId: bookId,
              deviceId: currentDeviceId,
              entityType: 'transaction',
              entityId: txId,
              operation: 'delete',
              baseVersion: tx.version,
              payloadJson: jsonEncode({'deleted': true}),
              createdAt: DateTime.now().toUtc(),
            ),
          );
    });
  }

  Future<void> restoreTransaction(
    String transactionId,
    String bookId, {
    int? expectedVersion,
    String? mutationId,
  }) async {
    final currentDeviceId = await deviceId;
    await _db.transaction(() async {
      final tx = await (_db.select(_db.transactions)
            ..where(
              (table) =>
                  table.id.equals(transactionId) & table.bookId.equals(bookId),
            ))
          .getSingleOrNull();
      if (tx == null || tx.deletedAt == null) {
        throw StaleTransactionException('transaction not found');
      }
      if (expectedVersion != null && tx.version != expectedVersion) {
        throw StaleTransactionException(
          'transaction changed; refresh before editing',
        );
      }

      final entries = await (_db.select(_db.transactionEntries)
            ..where((entry) => entry.transactionId.equals(transactionId))
            ..orderBy([(entry) => OrderingTerm.asc(entry.entryIndex)]))
          .get();
      final nextVersion = tx.version + 1;
      await (_db.update(_db.transactions)
            ..where((table) => table.id.equals(transactionId)))
          .write(
        TransactionsCompanion(
          deletedAt: const Value(null),
          version: Value(nextVersion),
        ),
      );
      final payloadJson = _transactionPayloadJson(
        description: tx.description,
        occurredAt: tx.occurredAt,
        source: tx.source,
        sourceEventFingerprint: tx.sourceEventFingerprint,
        entries: [
          for (final entry in entries)
            {
              'accountId': entry.accountId,
              'amountMinor': entry.amountMinor,
              'currency': entry.currencyCode,
            },
        ],
      );
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: mutationId ?? newId(),
              bookId: bookId,
              deviceId: currentDeviceId,
              entityType: 'transaction',
              entityId: transactionId,
              operation: 'update',
              baseVersion: tx.version,
              payloadJson: payloadJson,
              createdAt: DateTime.now().toUtc(),
            ),
          );
    });
  }

  Future<List<PendingMutationRow>> listPending(String bookId) {
    return (_db.select(_db.pendingMutations)
          ..where((t) => t.bookId.equals(bookId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  Future<void> removePending(String mutationId) async {
    await (_db.delete(_db.pendingMutations)
          ..where((t) => t.mutationId.equals(mutationId)))
        .go();
  }

  Future<void> retryCategoryMutationAsRoot(String mutationId) async {
    await _db.transaction(() async {
      final pending = await (_db.select(_db.pendingMutations)
            ..where((table) => table.mutationId.equals(mutationId)))
          .getSingleOrNull();
      if (pending == null) return;
      if (pending.entityType != 'account') {
        throw StateError('category repair requires an account mutation');
      }

      final decoded = jsonDecode(pending.payloadJson);
      if (decoded is! Map) {
        throw const FormatException('account payload must be a JSON object');
      }
      final payload = Map<String, dynamic>.from(decoded)
        ..['parentAccountId'] = null;

      final updated = await (_db.update(_db.accounts)
            ..where((table) => table.id.equals(pending.entityId)))
          .write(const AccountsCompanion(parentAccountId: Value(null)));
      if (updated != 1) throw StateError('category not found');

      await (_db.delete(_db.pendingMutations)
            ..where((table) => table.mutationId.equals(mutationId)))
          .go();
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: newId(),
              bookId: pending.bookId,
              deviceId: pending.deviceId,
              entityType: pending.entityType,
              entityId: pending.entityId,
              operation: pending.operation,
              baseVersion: pending.baseVersion,
              payloadJson: jsonEncode(payload),
              createdAt: pending.createdAt,
            ),
          );
    });
  }

  Future<void> renewPendingMutation(String mutationId) async {
    await _db.transaction(() async {
      final pending = await (_db.select(_db.pendingMutations)
            ..where((table) => table.mutationId.equals(mutationId)))
          .getSingleOrNull();
      if (pending == null) return;

      await (_db.delete(_db.pendingMutations)
            ..where((table) => table.mutationId.equals(mutationId)))
          .go();
      await _db.into(_db.pendingMutations).insert(
            PendingMutationsCompanion.insert(
              mutationId: newId(),
              bookId: pending.bookId,
              deviceId: pending.deviceId,
              entityType: pending.entityType,
              entityId: pending.entityId,
              operation: pending.operation,
              baseVersion: pending.baseVersion,
              payloadJson: pending.payloadJson,
              createdAt: pending.createdAt,
            ),
          );
    });
  }

  Future<SyncState?> syncState(String bookId) {
    return (_db.select(_db.syncStates)..where((t) => t.bookId.equals(bookId)))
        .getSingleOrNull();
  }

  Future<void> updateSyncState({
    required String bookId,
    int? cursor,
    String? remoteBookId,
    String? lastError,
  }) async {
    final existing = await syncState(bookId);
    if (existing == null) {
      await _db.into(_db.syncStates).insert(
            SyncStatesCompanion.insert(
              bookId: bookId,
              deviceId: await deviceId,
              cursor: Value(cursor ?? 0),
              remoteBookId: Value(remoteBookId),
              lastError: Value(lastError),
              updatedAt: DateTime.now().toUtc(),
            ),
          );
      return;
    }
    await (_db.update(_db.syncStates)..where((t) => t.bookId.equals(bookId)))
        .write(
      SyncStatesCompanion(
        cursor: cursor != null ? Value(cursor) : const Value.absent(),
        deviceId: Value(await deviceId),
        remoteBookId:
            remoteBookId != null ? Value(remoteBookId) : const Value.absent(),
        lastError: Value(lastError),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<void> applyRemoteDelete({
    required String entityId,
    required int version,
  }) async {
    await (_db.update(_db.transactions)..where((t) => t.id.equals(entityId)))
        .write(
      TransactionsCompanion(
        deletedAt: Value(DateTime.now().toUtc()),
        version: Value(version),
      ),
    );
  }

  Future<void> addConflict({
    required String bookId,
    required String entityId,
    required String reason,
    required String localPayloadJson,
    int? remoteVersion,
  }) {
    return _db.into(_db.syncConflicts).insert(
          SyncConflictsCompanion.insert(
            id: newId(),
            bookId: bookId,
            entityId: entityId,
            reason: reason,
            localPayloadJson: localPayloadJson,
            remoteVersion: Value(remoteVersion),
            createdAt: DateTime.now().toUtc(),
          ),
        );
  }

  Future<List<SyncConflict>> listConflicts(String bookId) {
    return (_db.select(_db.syncConflicts)
          ..where((t) => t.bookId.equals(bookId))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  Future<void> resolveConflict(
    String id, {
    required ConflictResolution resolution,
  }) async {
    final currentDeviceId =
        resolution == ConflictResolution.keepLocal ? await deviceId : null;
    await _db.transaction(() async {
      final conflict = await (_db.select(_db.syncConflicts)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (conflict == null) return;

      if (resolution == ConflictResolution.keepLocal) {
        final decoded = jsonDecode(conflict.localPayloadJson);
        if (decoded is! Map) {
          throw const FormatException('conflict payload must be a JSON object');
        }
        final operation = decoded['deleted'] == true ? 'delete' : 'update';
        await _db.into(_db.pendingMutations).insert(
              PendingMutationsCompanion.insert(
                mutationId: newId(),
                bookId: conflict.bookId,
                deviceId: currentDeviceId!,
                entityType: 'transaction',
                entityId: conflict.entityId,
                operation: operation,
                baseVersion: conflict.remoteVersion ?? 0,
                payloadJson: conflict.localPayloadJson,
                createdAt: DateTime.now().toUtc(),
              ),
            );
      }
      await (_db.delete(_db.syncConflicts)
            ..where((t) => t.id.equals(conflict.id)))
          .go();
    });
  }

  Future<void> applyRemoteUpsert({
    required String entityId,
    required String bookId,
    required int version,
    required Map<String, dynamic> payload,
  }) async {
    final occurredAt = await _remoteOccurredAt(entityId, payload);
    await _db.transaction(() async {
      await _db.into(_db.transactions).insertOnConflictUpdate(
            TransactionsCompanion.insert(
              id: entityId,
              bookId: bookId,
              occurredAt: occurredAt,
              description: Value(payload['description'] as String?),
              version: Value(version),
              createdAt: DateTime.now().toUtc(),
              deletedAt: const Value(null),
            ),
          );
      await (_db.delete(_db.transactionEntries)
            ..where((e) => e.transactionId.equals(entityId)))
          .go();
      final entries = (payload['entries'] as List?) ?? const [];
      var index = 0;
      for (final raw in entries) {
        final e = Map<String, dynamic>.from(raw as Map);
        await _db.into(_db.transactionEntries).insert(
              TransactionEntriesCompanion.insert(
                id: '$entityId-$index',
                transactionId: entityId,
                accountId: e['accountId'] as String,
                amountMinor: e['amountMinor'].toString(),
                currencyCode: (e['currency'] as String?) ?? 'CNY',
                entryIndex: index,
              ),
            );
        index++;
      }
    });
  }

  Future<DateTime> _remoteOccurredAt(
    String entityId,
    Map<String, dynamic> payload,
  ) async {
    if (payload.containsKey('occurredAt')) {
      final raw = payload['occurredAt'];
      if (raw is! String) {
        throw const FormatException(
          'transaction occurredAt must be an RFC 3339 string',
        );
      }
      final match = _rfc3339Timestamp.firstMatch(raw);
      final parsed = DateTime.tryParse(raw);
      if (match == null || parsed == null || !_validRfc3339Parts(match)) {
        throw const FormatException(
          'transaction occurredAt must be an RFC 3339 string',
        );
      }
      return parsed.toUtc();
    }

    final existing = await (_db.select(_db.transactions)
          ..where((table) => table.id.equals(entityId)))
        .getSingleOrNull();
    return existing?.occurredAt ?? DateTime.now().toUtc();
  }

  static bool _validRfc3339Parts(RegExpMatch match) {
    int part(int index) => int.parse(match.group(index)!);

    final year = part(1);
    final month = part(2);
    final day = part(3);
    final hour = part(4);
    final minute = part(5);
    final second = part(6);
    final offsetHour = match.group(7);
    final offsetMinute = match.group(8);
    final date = DateTime.utc(year, month, day);

    return date.year == year &&
        date.month == month &&
        date.day == day &&
        hour <= 23 &&
        minute <= 59 &&
        second <= 59 &&
        (offsetHour == null || int.parse(offsetHour) <= 23) &&
        (offsetMinute == null || int.parse(offsetMinute) <= 59);
  }

  String newId() {
    _seq += 1;
    return 'id_${DateTime.now().microsecondsSinceEpoch}_$_seq';
  }
}

enum TransactionSummaryKind { expense, income, transfer, adjustment }

class TransactionSummary {
  TransactionSummary({
    required this.id,
    required this.occurredAt,
    required this.description,
    required this.entryCount,
    this.version = 1,
    this.kind = TransactionSummaryKind.adjustment,
    BigInt? amountMinor,
    this.categoryName,
    this.accountName,
    this.categoryAccountId,
    this.accountId,
    this.toAccountId,
    this.source,
  }) : amountMinor = amountMinor ?? BigInt.zero;

  final String id;
  final DateTime occurredAt;
  final String? description;
  final int entryCount;
  final int version;
  final TransactionSummaryKind kind;
  final BigInt amountMinor;
  final String? categoryName;
  final String? accountName;
  final String? categoryAccountId;
  final String? accountId;
  final String? toAccountId;
  final String? source;

  /// True if this transaction came from the auto-ledger pipeline.
  bool get isAutoLedger => source == 'auto_ledger';
}

class EditableTransaction {
  const EditableTransaction({
    required this.id,
    required this.bookId,
    required this.version,
    required this.occurredAt,
    required this.kind,
    required this.amountMinor,
    required this.description,
    this.entryCount = 2,
    this.isAiEditable = true,
    this.categoryAccountId,
    this.accountId,
    this.toAccountId,
    this.categoryName,
    this.accountName,
    this.toAccountName,
    this.source,
    this.sourceEventFingerprint,
    this.deletedAt,
  });

  final String id;
  final String bookId;
  final int version;
  final DateTime occurredAt;
  final TransactionSummaryKind kind;
  final BigInt amountMinor;
  final int entryCount;
  final bool isAiEditable;
  final String? description;
  final String? categoryAccountId;
  final String? accountId;
  final String? toAccountId;
  final String? categoryName;
  final String? accountName;
  final String? toAccountName;
  final String? source;
  final String? sourceEventFingerprint;
  final DateTime? deletedAt;
}

class _TransactionDetails {
  const _TransactionDetails({
    required this.kind,
    required this.amountMinor,
    required this.categoryName,
    required this.accountName,
    this.categoryAccountId,
    this.accountId,
    this.toAccountId,
  });

  final TransactionSummaryKind kind;
  final BigInt amountMinor;
  final String? categoryName;
  final String? accountName;
  final String? categoryAccountId;
  final String? accountId;
  final String? toAccountId;
}

typedef PendingMutationRow = PendingMutation;
