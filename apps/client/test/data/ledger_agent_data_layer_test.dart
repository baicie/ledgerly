import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late AppDatabase database;
  late LedgerRepository repository;
  late LedgerAppService service;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    repository = LedgerRepository(
      database,
      deviceIdLoader: () async => 'agent-data-device',
    );
    await repository.seedIfEmpty();
    service = LedgerAppService(repository);
  });

  tearDown(() => database.close());

  test('archived accounts are hidden by default and queue archived mutation',
      () async {
    const accountId = 'account-archive';
    await repository.createLocalAccount(
      id: accountId,
      bookId: defaultBookId,
      name: 'Travel Card',
      type: 'asset',
    );

    await service.archiveAccount(accountId);

    expect(
      (await repository.listAccounts(defaultBookId))
          .where((account) => account.id == accountId),
      isEmpty,
    );
    final archived = (await repository.listAccounts(
      defaultBookId,
      includeArchived: true,
    ))
        .singleWhere((account) => account.id == accountId);
    expect(archived.archivedAt, isNotNull);

    final pending = (await repository.listPending(defaultBookId)).last;
    expect(pending.operation, 'update');
    final payload = jsonDecode(pending.payloadJson) as Map<String, dynamic>;
    expect(payload['archived'], isTrue);
  });

  test('archived categories are filtered from listCategories', () async {
    final categoryId = await service.createCategory(
      name: '旧分类',
      type: 'expense',
    );
    await repository.archiveLocalAccount(categoryId);

    expect(
      (await repository.listCategories(defaultBookId, 'expense'))
          .where((category) => category.id == categoryId),
      isEmpty,
    );
    expect(
      (await repository.listCategories(
        defaultBookId,
        'expense',
        includeArchived: true,
      ))
          .where((category) => category.id == categoryId),
      hasLength(1),
    );
  });

  test('remote account upsert applies the archived payload flag', () async {
    const accountId = 'remote-archive-account';
    await repository.applyRemoteAccountUpsert(
      entityId: accountId,
      bookId: defaultBookId,
      payload: {
        'name': 'Remote Card',
        'accountType': 'asset',
        'currency': 'CNY',
        'parentAccountId': null,
        'archived': true,
      },
    );

    expect(
      (await repository.listAccounts(defaultBookId))
          .where((account) => account.id == accountId),
      isEmpty,
    );
    expect(
      (await repository.listAccounts(
        defaultBookId,
        includeArchived: true,
      ))
          .singleWhere((account) => account.id == accountId)
          .archivedAt,
      isNotNull,
    );

    await repository.applyRemoteAccountUpsert(
      entityId: accountId,
      bookId: defaultBookId,
      payload: {
        'name': 'Remote Card',
        'accountType': 'asset',
        'currency': 'CNY',
        'parentAccountId': null,
        'archived': false,
      },
    );
    expect(
      (await repository.listAccounts(defaultBookId))
          .where((account) => account.id == accountId),
      hasLength(1),
    );
  });

  test('merging categories rewrites entries, budgets, rules, and children',
      () async {
    final sourceId = await service.createCategory(
      name: '待合并分类',
      type: 'expense',
    );
    final targetId = await service.createCategory(
      name: '目标分类',
      type: 'expense',
    );
    final childId = await service.createCategory(
      name: '子分类',
      type: 'expense',
      parentCategoryId: sourceId,
    );
    await service.createExpense(
      expenseAccountId: sourceId,
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(2500),
      description: 'Merge me',
    );

    final budgets = LocalBudgetRepository(database);
    await budgets.insert(
      id: 'budget-merge',
      bookId: defaultBookId,
      name: '餐饮预算',
      amountMinor: BigInt.from(100000),
      categoryAccountId: sourceId,
    );
    final recurring = LocalRecurringRepository(database);
    await recurring.insert(
      bookId: defaultBookId,
      name: '每月餐费',
      kind: 'expense',
      amountMinor: BigInt.from(5000),
      categoryAccountId: sourceId,
      accountId: accountKeyCash(defaultBookId),
      dayOfMonth: 5,
    );

    await service.mergeCategories(sourceId: sourceId, targetId: targetId);

    final summary = (await repository.watchSummariesSync(defaultBookId)).single;
    expect(summary.categoryAccountId, targetId);
    expect(summary.categoryName, '目标分类');
    final entries = await (database.select(database.transactionEntries)
          ..where((entry) => entry.transactionId.equals(summary.id)))
        .get();
    expect(
      entries
          .singleWhere(
              (entry) => entry.accountId != accountKeyCash(defaultBookId))
          .accountId,
      targetId,
    );
    expect(
      (await budgets.get(id: 'budget-merge', bookId: defaultBookId))!
          .categoryAccountId,
      targetId,
    );
    expect(
      (await recurring.list(defaultBookId)).single.categoryAccountId,
      targetId,
    );
    final child = (await repository.listAccounts(
      defaultBookId,
      includeArchived: true,
    ))
        .singleWhere((account) => account.id == childId);
    expect(child.parentAccountId, targetId);

    final source = (await repository.listAccounts(
      defaultBookId,
      includeArchived: true,
    ))
        .singleWhere((account) => account.id == sourceId);
    expect(source.archivedAt, isNotNull);
    expect(
      (await repository.listCategories(defaultBookId, 'expense'))
          .where((category) => category.id == sourceId),
      isEmpty,
    );
  });

  test('deleting a referenced category fails and deleting an unused one works',
      () async {
    final referencedId = await service.createCategory(
      name: '有引用分类',
      type: 'expense',
    );
    await service.createExpense(
      expenseAccountId: referencedId,
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(900),
    );

    await expectLater(
      service.deleteCategory(referencedId),
      throwsA(isA<StateError>()),
    );
    expect(
      (await repository.listCategories(defaultBookId, 'expense'))
          .where((category) => category.id == referencedId),
      hasLength(1),
    );

    final unusedId = await service.createCategory(
      name: '空分类',
      type: 'income',
    );
    await service.deleteCategory(unusedId);
    expect(
      (await repository.listCategories(defaultBookId, 'income'))
          .where((category) => category.id == unusedId),
      isEmpty,
    );
  });

  test('soft-deleted transactions can be found by fingerprint and restored',
      () async {
    const fingerprint = 'source-fingerprint-restore';
    await service.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3600),
      description: '恢复测试',
      source: 'auto_ledger',
      clientEventId: 'restore-event',
      sourceEventFingerprint: fingerprint,
    );
    final summary = (await repository.watchSummariesSync(defaultBookId)).single;
    final originalVersion = summary.version;
    final createMutation = (await repository.listPending(defaultBookId)).single;
    await repository.removePending(createMutation.mutationId);

    await repository.softDeleteTransaction(
      summary.id,
      defaultBookId,
      expectedVersion: originalVersion,
    );

    expect(
      await repository.findTransactionBySourceEventFingerprint(
        defaultBookId,
        fingerprint,
        includeDeleted: false,
      ),
      isNull,
    );
    final deleted = await repository.findTransactionBySourceEventFingerprint(
      defaultBookId,
      fingerprint,
    );
    expect(deleted, isNotNull);
    expect(deleted!.deletedAt, isNotNull);
    expect(deleted.amountMinor, BigInt.from(3600));
    expect(deleted.categoryAccountId, accountKeyFood(defaultBookId));
    expect(deleted.accountId, accountKeyCash(defaultBookId));

    final deletedSummaries = await repository.listDeletedTransactionSummaries(
      defaultBookId,
    );
    expect(deletedSummaries, hasLength(1));
    expect(deletedSummaries.single.id, summary.id);
    expect(deletedSummaries.single.amountMinor, BigInt.from(3600));
    expect(deletedSummaries.single.categoryName, 'Food');
    expect(deletedSummaries.single.accountName, 'Cash');

    final deleteMutation = (await repository.listPending(defaultBookId)).single;
    await repository.removePending(deleteMutation.mutationId);
    await repository.restoreTransaction(
      summary.id,
      defaultBookId,
      expectedVersion: originalVersion + 1,
    );

    final restored = await repository.findTransactionBySourceEventFingerprint(
      defaultBookId,
      fingerprint,
    );
    expect(restored, isNotNull);
    expect(restored!.deletedAt, isNull);
    expect(restored.version, originalVersion + 2);
    expect(await repository.listDeletedTransactionSummaries(defaultBookId),
        isEmpty);

    final mutation = (await repository.listPending(defaultBookId)).single;
    expect(mutation.operation, 'update');
    expect(mutation.baseVersion, originalVersion + 1);
    final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
    expect(payload['entries'], hasLength(2));
    expect(payload.containsKey('deleted'), isFalse);
  });

  test('v16 migration adds the nullable accounts archived_at column', () async {
    await database.close();
    final underlying = sqlite3.openInMemory();
    underlying.execute('''
      CREATE TABLE accounts (
        id TEXT NOT NULL PRIMARY KEY,
        book_id TEXT NOT NULL,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        currency_code TEXT NOT NULL,
        parent_account_id TEXT
      );
      PRAGMA user_version = 15;
    ''');
    final migrated = AppDatabase.forTesting(NativeDatabase.opened(underlying));
    addTearDown(migrated.close);

    final columns =
        await migrated.customSelect("PRAGMA table_info('accounts')").get();
    expect(
      columns.map((column) => column.read<String>('name')),
      contains('archived_at'),
    );
  });
}
