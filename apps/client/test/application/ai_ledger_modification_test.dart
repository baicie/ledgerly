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
