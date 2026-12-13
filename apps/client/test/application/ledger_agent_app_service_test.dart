import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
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
      deviceIdLoader: () async => 'agent-app-device',
    );
    await repository.seedIfEmpty();
    service = LedgerAppService(repository);
  });

  tearDown(() => database.close());

  test('createAdjustmentFromAi persists balanced entries with stable mutation',
      () async {
    final occurredAt = DateTime.utc(2026, 5, 1, 8);
    final transactionId = await service.createAdjustmentFromAi(
      entries: [
        (
          accountId: accountKeyFood(defaultBookId),
          amountMinor: BigInt.from(1200),
        ),
        (
          accountId: accountKeyCash(defaultBookId),
          amountMinor: BigInt.from(-1200),
        ),
      ],
      occurredAt: occurredAt,
      description: 'AI 调整',
      source: 'ai_agent',
      clientEventId: 'adjustment-event',
      sourceEventFingerprint: 'adjustment-fingerprint',
    );

    final entries = await (database.select(database.transactionEntries)
          ..where((entry) => entry.transactionId.equals(transactionId))
          ..orderBy([(entry) => OrderingTerm.asc(entry.entryIndex)]))
        .get();
    expect(entries, hasLength(2));
    expect(entries.first.id, '$transactionId-0');
    expect(entries.first.entryIndex, 0);
    expect(entries.last.id, '$transactionId-1');
    expect(entries.last.entryIndex, 1);
    expect(entries.first.amountMinor, '1200');
    expect(entries.last.amountMinor, '-1200');

    final summary = (await repository.watchSummariesSync(defaultBookId)).single;
    expect(summary.occurredAt.toUtc(), occurredAt);
    final mutation = (await repository.listPending(defaultBookId)).single;
    expect(
      mutation.mutationId,
      'evt:$defaultBookId:adjustment-event',
    );
    final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
    expect(payload['entries'], hasLength(2));
    expect(payload['description'], 'AI 调整');
  });

  test('createAdjustmentFromAi rejects invalid balances, amounts, and accounts',
      () async {
    await expectLater(
      service.createAdjustmentFromAi(
        entries: [
          (
            accountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(1000),
          ),
          (
            accountId: accountKeyCash(defaultBookId),
            amountMinor: BigInt.from(-999),
          ),
        ],
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      service.createAdjustmentFromAi(
        entries: [
          (
            accountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.zero,
          ),
          (
            accountId: accountKeyCash(defaultBookId),
            amountMinor: BigInt.zero,
          ),
        ],
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      service.createAdjustmentFromAi(
        entries: [
          (
            accountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(1000),
          ),
        ],
      ),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      service.createAdjustmentFromAi(
        entries: [
          (
            accountId: 'missing-account',
            amountMinor: BigInt.from(1000),
          ),
          (
            accountId: accountKeyCash(defaultBookId),
            amountMinor: BigInt.from(-1000),
          ),
        ],
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('createAdjustmentFromAi rejects mixed account currencies', () async {
    await repository.createLocalAccount(
      id: 'account-usd',
      bookId: defaultBookId,
      name: 'USD Wallet',
      type: 'asset',
      currencyCode: 'USD',
    );

    await expectLater(
      service.createAdjustmentFromAi(
        entries: [
          (
            accountId: accountKeyFood(defaultBookId),
            amountMinor: BigInt.from(1000),
          ),
          (
            accountId: 'account-usd',
            amountMinor: BigInt.from(-1000),
          ),
        ],
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('account and category wrappers enforce existence and type', () async {
    final categoryId = await service.createCategory(
      name: '可归档分类',
      type: 'expense',
    );
    await service.archiveAccount(categoryId);
    expect(
      (await repository.listCategories(defaultBookId, 'expense'))
          .where((category) => category.id == categoryId),
      isEmpty,
    );

    await expectLater(
      service.deleteCategory(accountKeyBank(defaultBookId)),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      service.deleteAccount('missing-account'),
      throwsA(isA<StateError>()),
    );

    const walletId = 'wallet-wrapper';
    await repository.createLocalAccount(
      id: walletId,
      bookId: defaultBookId,
      name: 'Wallet',
      type: 'asset',
    );
    await service.archiveAccount(walletId);
    expect(
      (await repository.listAccounts(defaultBookId))
          .where((account) => account.id == walletId),
      isEmpty,
    );

    final bankId = accountKeyBank(defaultBookId);
    await service.mergeAccounts(
      sourceId: walletId,
      targetId: bankId,
    );
    final merged = (await repository.listAccounts(defaultBookId))
        .singleWhere((account) => account.id == bankId);
    expect(merged.name, 'Bank');
    expect(
      (await repository.listAccounts(
        defaultBookId,
        includeArchived: true,
      ))
          .singleWhere((account) => account.id == walletId)
          .archivedAt,
      isNotNull,
    );
  });
}
