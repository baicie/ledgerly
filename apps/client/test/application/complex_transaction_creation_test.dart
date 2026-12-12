import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase database;
  late LedgerRepository repository;
  late LedgerAppService service;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    repository = LedgerRepository(
      database,
      deviceIdLoader: () async => 'complex-transaction-device',
    );
    await repository.seedIfEmpty();
    service = LedgerAppService(repository);
  });

  tearDown(() => database.close());

  Future<List<TransactionEntry>> loadEntries(String transactionId) async {
    final entries = await (database.select(database.transactionEntries)
          ..where((entry) => entry.transactionId.equals(transactionId)))
        .get();
    entries.sort((left, right) => left.entryIndex.compareTo(right.entryIndex));
    return entries;
  }

  Future<void> expectArgumentError(
    Future<void> future,
    String messagePart,
  ) {
    return expectLater(
      future,
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message?.toString(),
          'message',
          contains(messagePart),
        ),
      ),
    );
  }

  test('createSplitExpense writes split entries and a pending create',
      () async {
    await service.createSplitExpense(
      fundingAccountId: accountKeyCash(defaultBookId),
      splits: [
        (
          expenseAccountId: accountKeyFood(defaultBookId),
          amountMinor: BigInt.from(2000),
        ),
        (
          expenseAccountId: accountKeyTransport(defaultBookId),
          amountMinor: BigInt.from(1500),
        ),
      ],
      description: '周末采购',
      occurredAt: DateTime.utc(2026, 12, 10, 12),
      source: 'ai_plan',
      clientEventId: 'split-1',
      sourceEventFingerprint: 'split-fingerprint',
    );

    final pending = (await repository.listPending(defaultBookId)).single;
    expect(pending.mutationId, 'evt:$defaultBookId:split-1');
    expect(pending.operation, 'create');
    expect(pending.entityType, 'transaction');
    final payload = jsonDecode(pending.payloadJson) as Map;
    expect(payload['description'], '周末采购');
    expect(payload['source'], 'ai_plan');
    expect(payload['sourceEventFingerprint'], 'split-fingerprint');
    expect(payload['entries'], [
      {
        'accountId': accountKeyFood(defaultBookId),
        'amountMinor': '2000',
        'currency': 'CNY',
      },
      {
        'accountId': accountKeyTransport(defaultBookId),
        'amountMinor': '1500',
        'currency': 'CNY',
      },
      {
        'accountId': accountKeyCash(defaultBookId),
        'amountMinor': '-3500',
        'currency': 'CNY',
      },
    ]);

    final entries = await loadEntries(pending.entityId);
    expect(
      entries.map((entry) => (entry.accountId, entry.amountMinor)),
      [
        (accountKeyFood(defaultBookId), '2000'),
        (accountKeyTransport(defaultBookId), '1500'),
        (accountKeyCash(defaultBookId), '-3500'),
      ],
    );
    final transaction = await (database.select(database.transactions)
          ..where((row) => row.id.equals(pending.entityId)))
        .getSingle();
    expect(transaction.source, 'ai_plan');
    expect(transaction.sourceEventFingerprint, 'split-fingerprint');

    final summary = (await repository.watchSummariesSync(defaultBookId)).single;
    expect(summary.entryCount, 3);
    expect(summary.amountMinor, BigInt.from(3500));
    expect(summary.categoryAccountId, accountKeyFood(defaultBookId));
    expect(summary.accountId, accountKeyCash(defaultBookId));
  });

  test('createRefund reverses the expense direction and queues a create',
      () async {
    await service.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(5000),
      description: '聚餐',
      occurredAt: DateTime.utc(2026, 12, 9, 12),
    );

    await service.createRefund(
      expenseAccountId: accountKeyFood(defaultBookId),
      refundToAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(2000),
      description: '退款',
      occurredAt: DateTime.utc(2026, 12, 10, 12),
      source: 'ai_plan',
      clientEventId: 'refund-1',
      sourceEventFingerprint: 'refund-fingerprint',
    );

    expect(
      await repository.accountBalance(accountKeyFood(defaultBookId)),
      BigInt.from(3000),
    );
    expect(
      await repository.accountBalance(accountKeyCash(defaultBookId)),
      BigInt.from(-3000),
    );

    final pending = (await repository.listPending(defaultBookId))
        .singleWhere((mutation) => mutation.mutationId.endsWith(':refund-1'));
    expect(pending.operation, 'create');
    final payload = jsonDecode(pending.payloadJson) as Map;
    expect(payload['source'], 'ai_plan');
    expect(payload['sourceEventFingerprint'], 'refund-fingerprint');
    expect(payload['entries'], [
      {
        'accountId': accountKeyCash(defaultBookId),
        'amountMinor': '2000',
        'currency': 'CNY',
      },
      {
        'accountId': accountKeyFood(defaultBookId),
        'amountMinor': '-2000',
        'currency': 'CNY',
      },
    ]);
    expect(
      (await loadEntries(pending.entityId))
          .map((entry) => (entry.accountId, entry.amountMinor)),
      [
        (accountKeyCash(defaultBookId), '2000'),
        (accountKeyFood(defaultBookId), '-2000'),
      ],
    );

    final refund = (await repository.watchSummariesSync(defaultBookId))
        .singleWhere((summary) => summary.id == pending.entityId);
    expect(refund.kind, TransactionSummaryKind.expense);
    expect(refund.amountMinor, BigInt.from(2000));
    expect(refund.categoryAccountId, accountKeyFood(defaultBookId));
    expect(refund.accountId, accountKeyCash(defaultBookId));
  });

  test('createSplitExpense rejects invalid amount, accounts, and sizes',
      () async {
    await expectArgumentError(
      service.createSplitExpense(
        fundingAccountId: accountKeyCash(defaultBookId),
        splits: [
          (
            expenseAccountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(2000),
          ),
        ],
      ),
      '至少需要两个',
    );
    await expectArgumentError(
      service.createSplitExpense(
        fundingAccountId: accountKeyCash(defaultBookId),
        splits: [
          (
            expenseAccountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.zero,
          ),
          (
            expenseAccountId: accountKeyTransport(defaultBookId),
            amountMinor: BigInt.from(1500),
          ),
        ],
      ),
      '金额必须大于 0',
    );
    await expectArgumentError(
      service.createSplitExpense(
        fundingAccountId: 'missing-funding',
        splits: [
          (
            expenseAccountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(2000),
          ),
          (
            expenseAccountId: accountKeyTransport(defaultBookId),
            amountMinor: BigInt.from(1500),
          ),
        ],
      ),
      '资金账户不存在',
    );
    await expectArgumentError(
      service.createSplitExpense(
        fundingAccountId: accountKeyFood(defaultBookId),
        splits: [
          (
            expenseAccountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(2000),
          ),
          (
            expenseAccountId: accountKeyTransport(defaultBookId),
            amountMinor: BigInt.from(1500),
          ),
        ],
      ),
      '资产或负债',
    );
    await expectArgumentError(
      service.createSplitExpense(
        fundingAccountId: accountKeyCash(defaultBookId),
        splits: [
          (
            expenseAccountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(2000),
          ),
          (
            expenseAccountId: accountKeyCash(defaultBookId),
            amountMinor: BigInt.from(1500),
          ),
        ],
      ),
      '支出账户',
    );

    expect(await repository.listPending(defaultBookId), isEmpty);
    expect(await repository.watchSummariesSync(defaultBookId), isEmpty);
  });

  test('createRefund rejects invalid amount and accounts', () async {
    await expectArgumentError(
      service.createRefund(
        expenseAccountId: accountKeyFood(defaultBookId),
        refundToAccountId: accountKeyCash(defaultBookId),
        amountMinor: BigInt.zero,
      ),
      '金额必须大于 0',
    );
    await expectArgumentError(
      service.createRefund(
        expenseAccountId: 'missing-expense',
        refundToAccountId: accountKeyCash(defaultBookId),
        amountMinor: BigInt.from(2000),
      ),
      '退款支出账户不存在',
    );
    await expectArgumentError(
      service.createRefund(
        expenseAccountId: accountKeyFood(defaultBookId),
        refundToAccountId: 'missing-target',
        amountMinor: BigInt.from(2000),
      ),
      '退款目标账户不存在',
    );
    await expectArgumentError(
      service.createRefund(
        expenseAccountId: accountKeyCash(defaultBookId),
        refundToAccountId: accountKeyCash(defaultBookId),
        amountMinor: BigInt.from(2000),
      ),
      '支出账户',
    );
    await expectArgumentError(
      service.createRefund(
        expenseAccountId: accountKeyFood(defaultBookId),
        refundToAccountId: accountKeyTransport(defaultBookId),
        amountMinor: BigInt.from(2000),
      ),
      '资产或负债',
    );

    expect(await repository.listPending(defaultBookId), isEmpty);
    expect(await repository.watchSummariesSync(defaultBookId), isEmpty);
  });
}
