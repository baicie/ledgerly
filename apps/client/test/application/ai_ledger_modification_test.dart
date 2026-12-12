import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_domain/ledger_domain.dart' as domain;
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late LedgerAppService app;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger =
        LedgerRepository(db, deviceIdLoader: () async => 'ai-write-device');
    app = LedgerAppService(ledger);
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<EditableTransaction> createExpense({
    required String description,
    required BigInt amount,
    required DateTime occurredAt,
  }) async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: amount,
      description: description,
      occurredAt: occurredAt.toUtc(),
    );
    final summary = (await ledger.watchSummariesSync(defaultBookId))
        .firstWhere((item) => item.description == description);
    return (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: summary.id,
    ))!;
  }

  Future<EditableTransaction> createSplitExpense() async {
    final accounts = await ledger.listAccounts(defaultBookId);
    domain.Account asDomain(Account account) {
      return domain.Account(
        id: domain.AccountId(account.id),
        bookId: domain.BookId(account.bookId),
        name: account.name,
        type: switch (account.type) {
          'asset' => domain.AccountType.asset,
          'liability' => domain.AccountType.liability,
          'expense' => domain.AccountType.expense,
          'income' => domain.AccountType.income,
          _ => throw StateError('unsupported account type ${account.type}'),
        },
        currency: domain.CurrencyCode.cny,
      );
    }

    final food = accounts.firstWhere(
      (account) => account.id == accountKeyFood(defaultBookId),
    );
    final transport = accounts.firstWhere(
      (account) => account.id == accountKeyTransport(defaultBookId),
    );
    final cash = accounts.firstWhere(
      (account) => account.id == accountKeyCash(defaultBookId),
    );
    final tx = LedgerAppService.factory.splitExpense(
      id: const domain.TransactionId('split-1'),
      bookId: const domain.BookId(defaultBookId),
      occurredAt: DateTime.utc(2026, 12, 10, 12),
      fundingAccount: asDomain(cash),
      splits: [
        (
          account: asDomain(food),
          amount: domain.Money(
            minorUnits: BigInt.from(2000),
            currency: domain.CurrencyCode.cny,
          ),
        ),
        (
          account: asDomain(transport),
          amount: domain.Money(
            minorUnits: BigInt.from(1500),
            currency: domain.CurrencyCode.cny,
          ),
        ),
      ],
      description: '超市与出行',
    );
    await ledger.saveDomainTransaction(tx, mutationId: 'split-create');
    return (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: tx.id.value,
    ))!;
  }

  Future<List<TransactionEntry>> loadEntries(String transactionId) async {
    final entries = await (db.select(db.transactionEntries)
          ..where((entry) => entry.transactionId.equals(transactionId)))
        .get();
    entries.sort((left, right) => left.entryIndex.compareTo(right.entryIndex));
    return entries;
  }

  test('editable transaction exposes local ids and display fields', () async {
    final current = await createExpense(
      description: '午餐',
      amount: BigInt.from(3800),
      occurredAt: DateTime(2026, 12, 10, 12),
    );

    expect(current.bookId, defaultBookId);
    expect(current.id, isNotEmpty);
    expect(current.version, 1);
    expect(current.amountMinor, BigInt.from(3800));
    expect(current.categoryAccountId, accountKeyFood(defaultBookId));
    expect(current.accountId, accountKeyCash(defaultBookId));
    expect(current.kind, TransactionSummaryKind.expense);
  });

  test('two-entry refunds are not considered AI-editable expenses', () async {
    final accounts = await ledger.listAccounts(defaultBookId);
    final expense = accounts.firstWhere(
      (account) => account.id == accountKeyFood(defaultBookId),
    );
    final refundTo = accounts.firstWhere(
      (account) => account.id == accountKeyCash(defaultBookId),
    );
    final tx = LedgerAppService.factory.refundExpense(
      id: const domain.TransactionId('refund-1'),
      bookId: const domain.BookId(defaultBookId),
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
      expenseAccount: domain.Account(
        id: domain.AccountId(expense.id),
        bookId: domain.BookId(defaultBookId),
        name: expense.name,
        type: domain.AccountType.expense,
        currency: domain.CurrencyCode.cny,
      ),
      refundToAccount: domain.Account(
        id: domain.AccountId(refundTo.id),
        bookId: domain.BookId(defaultBookId),
        name: refundTo.name,
        type: domain.AccountType.asset,
        currency: domain.CurrencyCode.cny,
      ),
      amount: domain.Money(
        minorUnits: BigInt.from(3800),
        currency: domain.CurrencyCode.cny,
      ),
      description: '退款',
    );
    await ledger.saveDomainTransaction(tx, mutationId: 'refund-mutation');

    final editable = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: tx.id.value,
    );
    expect(editable, isNotNull);
    expect(editable!.entryCount, 2);
    expect(editable.isAiEditable, isFalse);
  });

  test(
      'metadata-only AI edit preserves split entries and merges pending create',
      () async {
    final current = await createSplitExpense();
    expect(current.entryCount, 3);
    expect(current.isAiEditable, isFalse);
    final beforeEntries = await loadEntries(current.id);
    expect(beforeEntries, hasLength(3));

    final next = AiTransactionPatch(
      occurredAt: PatchValue<DateTime>.present(
        DateTime.utc(2026, 12, 11, 9),
      ),
      description: const PatchValue<String?>.present('拆分备注'),
    ).apply(current);

    await app.updateTransactionMetadataFromAi(current: current, next: next);

    final updated = (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: current.id,
    ))!;
    expect(updated.version, current.version + 1);
    expect(updated.occurredAt.toUtc(), DateTime.utc(2026, 12, 11, 9));
    expect(updated.description, '拆分备注');
    expect(updated.entryCount, 3);
    expect(updated.amountMinor, current.amountMinor);
    expect(updated.categoryAccountId, current.categoryAccountId);
    expect(updated.accountId, current.accountId);
    expect(updated.isAiEditable, isFalse);

    final afterEntries = await loadEntries(current.id);
    expect(afterEntries, hasLength(beforeEntries.length));
    for (var index = 0; index < beforeEntries.length; index++) {
      expect(afterEntries[index].id, beforeEntries[index].id);
      expect(afterEntries[index].accountId, beforeEntries[index].accountId);
      expect(afterEntries[index].amountMinor, beforeEntries[index].amountMinor);
      expect(
          afterEntries[index].currencyCode, beforeEntries[index].currencyCode);
      expect(afterEntries[index].entryIndex, beforeEntries[index].entryIndex);
    }

    final pending = await ledger.listPending(defaultBookId);
    expect(pending, hasLength(1));
    expect(pending.single.operation, 'create');
    expect(pending.single.entityId, current.id);
    final payload = jsonDecode(pending.single.payloadJson) as Map;
    expect(payload['description'], '拆分备注');
    expect(
      payload['occurredAt'],
      DateTime.utc(2026, 12, 11, 9).toIso8601String(),
    );
    expect(payload['entries'], [
      for (final entry in beforeEntries)
        {
          'accountId': entry.accountId,
          'amountMinor': entry.amountMinor,
          'currency': entry.currencyCode,
        },
    ]);
  });

  test('metadata-only AI edit queues an update without a pending create',
      () async {
    final current = await createSplitExpense();
    for (final mutation in await ledger.listPending(defaultBookId)) {
      await ledger.removePending(mutation.mutationId);
    }
    final next = const AiTransactionPatch(
      description: PatchValue<String?>.present('同步后的备注'),
    ).apply(current);

    await app.updateTransactionMetadataFromAi(current: current, next: next);

    final pending = await ledger.listPending(defaultBookId);
    expect(pending, hasLength(1));
    expect(pending.single.operation, 'update');
    expect(pending.single.entityId, current.id);
    expect(pending.single.baseVersion, current.version);
    final payload = jsonDecode(pending.single.payloadJson) as Map;
    expect(payload['description'], '同步后的备注');
    expect(payload['entries'], hasLength(3));
  });

  test('metadata-only AI edit rejects stale versions', () async {
    final current = await createSplitExpense();
    final firstNext = const AiTransactionPatch(
      description: PatchValue<String?>.present('第一次修改'),
    ).apply(current);
    await app.updateTransactionMetadataFromAi(
      current: current,
      next: firstNext,
    );

    final staleNext = const AiTransactionPatch(
      description: PatchValue<String?>.present('过期修改'),
    ).apply(current);
    await expectLater(
      app.updateTransactionMetadataFromAi(
        current: current,
        next: staleNext,
      ),
      throwsA(isA<StaleTransactionException>()),
    );

    final unchanged = (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: current.id,
    ))!;
    expect(unchanged.version, current.version + 1);
    expect(unchanged.description, '第一次修改');
    expect(await loadEntries(current.id), hasLength(3));
  });

  test('metadata-only AI edit rejects structural changes', () async {
    final current = await createSplitExpense();
    final invalidPatches = [
      AiTransactionPatch(
        amountMinor:
            PatchValue<BigInt>.present(current.amountMinor + BigInt.one),
      ).apply(current),
      const AiTransactionPatch(
        categoryAccountId: PatchValue<String>.present('other-category'),
      ).apply(current),
      const AiTransactionPatch(
        accountId: PatchValue<String>.present('other-account'),
      ).apply(current),
      const AiTransactionPatch(
        toAccountId: PatchValue<String>.present('other-target'),
      ).apply(current),
    ];

    for (final next in invalidPatches) {
      await expectLater(
        app.updateTransactionMetadataFromAi(current: current, next: next),
        throwsA(isA<StateError>()),
      );
    }

    final unchanged = (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: current.id,
    ))!;
    expect(unchanged.version, current.version);
    expect(unchanged.amountMinor, current.amountMinor);
    expect(await loadEntries(current.id), hasLength(3));
  });

  test('AI batch update is atomic and enters the existing mutation queue',
      () async {
    final first = await createExpense(
      description: '午餐',
      amount: BigInt.from(3800),
      occurredAt: DateTime(2026, 12, 10, 12),
    );
    final second = await createExpense(
      description: '晚餐',
      amount: BigInt.from(2600),
      occurredAt: DateTime(2026, 12, 10, 19),
    );
    final firstPatch = AiTransactionPatch(
      amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
    ).apply(first);
    final secondPatch = const AiTransactionPatch(
      description: PatchValue<String?>.present('晚饭'),
    ).apply(second);

    await app.updateTransactionsFromAi([
      AiResolvedTransactionUpdate(current: first, next: firstPatch),
      AiResolvedTransactionUpdate(current: second, next: secondPatch),
    ]);

    final summaries = await ledger.watchSummariesSync(defaultBookId);
    expect(
      summaries.firstWhere((item) => item.id == first.id).amountMinor,
      BigInt.from(4200),
    );
    expect(
      summaries.firstWhere((item) => item.id == second.id).description,
      '晚饭',
    );
    expect(
      (await ledger.getEditableTransaction(
        bookId: defaultBookId,
        transactionId: first.id,
      ))!
          .version,
      2,
    );
    final pending = await ledger.listPending(defaultBookId);
    expect(pending, hasLength(2));
    final firstPending = pending.firstWhere(
      (mutation) => mutation.entityId == first.id,
    );
    expect(firstPending.operation, 'create');
    expect(
      (jsonDecode(firstPending.payloadJson) as Map)['description'],
      '午餐',
    );
    final payloadEntries =
        (jsonDecode(firstPending.payloadJson) as Map)['entries'] as List;
    expect(
      payloadEntries.any((entry) => entry['amountMinor'] == '4200'),
      isTrue,
    );
  });

  test('a stale member rolls back the entire AI batch', () async {
    final first = await createExpense(
      description: '午餐',
      amount: BigInt.from(3800),
      occurredAt: DateTime(2026, 12, 10, 12),
    );
    final second = await createExpense(
      description: '晚餐',
      amount: BigInt.from(2600),
      occurredAt: DateTime(2026, 12, 10, 19),
    );
    await app.updateExpense(
      transactionId: second.id,
      occurredAt: second.occurredAt,
      version: second.version,
      expenseAccountId: second.categoryAccountId!,
      fundingAccountId: second.accountId!,
      amountMinor: BigInt.from(2700),
      description: second.description,
    );
    final nextFirst = AiTransactionPatch(
      amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
    ).apply(first);
    final nextSecond = AiTransactionPatch(
      amountMinor: PatchValue<BigInt>.present(BigInt.from(2900)),
    ).apply(second);

    await expectLater(
      app.updateTransactionsFromAi([
        AiResolvedTransactionUpdate(current: first, next: nextFirst),
        AiResolvedTransactionUpdate(current: second, next: nextSecond),
      ]),
      throwsA(isA<StaleTransactionException>()),
    );

    final currentFirst = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: first.id,
    );
    expect(currentFirst!.amountMinor, BigInt.from(3800));
    expect(currentFirst.version, 1);
  });

  test('checked AI delete rejects stale versions and writes a delete mutation',
      () async {
    final current = await createExpense(
      description: '午餐',
      amount: BigInt.from(3800),
      occurredAt: DateTime(2026, 12, 10, 12),
    );

    await expectLater(
      app.deleteTransactionFromAi(
        transactionId: current.id,
        baseVersion: current.version + 1,
      ),
      throwsA(isA<StaleTransactionException>()),
    );
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));

    await app.deleteTransactionFromAi(
      transactionId: current.id,
      baseVersion: current.version,
    );
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    final deleteMutation = (await ledger.listPending(defaultBookId))
        .firstWhere((mutation) => mutation.operation == 'delete');
    expect(deleteMutation.entityId, current.id);
    expect(deleteMutation.baseVersion, current.version);
  });
}
