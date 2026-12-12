import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late _CountingInterceptor interceptor;
  late AppDatabase database;
  late LedgerRepository repository;
  late LedgerAppService service;

  setUp(() async {
    interceptor = _CountingInterceptor();
    database = AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(interceptor),
    );
    repository = LedgerRepository(
      database,
      deviceIdLoader: () async => 'summary-query-device',
    );
    await repository.seedIfEmpty();
    service = LedgerAppService(repository);
  });

  tearDown(() => database.close());

  test('watchSummariesSync loads all entries in one query', () async {
    for (var day = 1; day <= 6; day++) {
      await _createExpense(
        service,
        amountMinor: BigInt.from(day * 100),
        description: 'Day $day',
        occurredAt: DateTime.utc(2026, 1, day, 12),
      );
    }
    interceptor.reset();

    final summaries = await repository.watchSummariesSync(defaultBookId);

    expect(summaries, hasLength(6));
    expect(summaries.first.amountMinor, BigInt.from(600));
    expect(summaries.first.entryCount, 2);
    expect(summaries.first.categoryName, 'Food');
    final entryQueries = interceptor.entryQueries;
    expect(entryQueries, hasLength(1));
    expect(entryQueries.single.args, hasLength(6));
  });

  test('empty transaction lists do not load entries', () async {
    interceptor.reset();

    expect(await repository.watchSummariesSync(defaultBookId), isEmpty);
    expect(
      await repository.listTransactionSummaries(defaultBookId),
      isEmpty,
    );
    expect(await repository.countTransactionSummaries(defaultBookId), 0);
    expect(interceptor.entryQueries, isEmpty);
  });

  test('paginates summaries with SQL filters and a separate count', () async {
    for (var day = 1; day <= 6; day++) {
      await _createExpense(
        service,
        amountMinor: BigInt.from(day * 100),
        description: 'Day $day',
        occurredAt: DateTime.utc(2026, 1, day, 12),
      );
    }
    interceptor.reset();

    final summaries = await repository.listTransactionSummaries(
      defaultBookId,
      start: DateTime.utc(2026, 1, 2),
      end: DateTime.utc(2026, 1, 6),
      limit: 2,
    );

    expect(
      summaries.map((summary) => summary.description),
      ['Day 5', 'Day 4'],
    );
    expect(
      summaries.map((summary) => summary.amountMinor),
      [BigInt.from(500), BigInt.from(400)],
    );
    expect(summaries.map((summary) => summary.entryCount), [2, 2]);
    final limitedEntryQuery = interceptor.entryQueries.single;
    expect(limitedEntryQuery.args, hasLength(2));

    interceptor.reset();
    final count = await repository.countTransactionSummaries(
      defaultBookId,
      start: DateTime.utc(2026, 1, 2),
      end: DateTime.utc(2026, 1, 6),
    );
    expect(count, 4);
    expect(interceptor.entryQueries, isEmpty);
  });

  test('all-time limit only loads entries for the selected page', () async {
    for (var day = 1; day <= 5; day++) {
      await _createExpense(
        service,
        amountMinor: BigInt.from(day * 100),
        description: 'Day $day',
        occurredAt: DateTime.utc(2026, 1, day, 12),
      );
    }
    interceptor.reset();

    final summaries = await repository.listTransactionSummaries(
      defaultBookId,
      limit: 2,
    );

    expect(summaries, hasLength(2));
    expect(interceptor.entryQueries.single.args, hasLength(2));
    expect(
      await repository.countTransactionSummaries(defaultBookId),
      5,
    );
  });

  test('pushes keyword matching into SQL for descriptions and accounts',
      () async {
    await _createExpense(
      service,
      amountMinor: BigInt.from(1200),
      description: 'Morning COFFEE',
      occurredAt: DateTime.utc(2026, 2, 1, 12),
    );
    await _createExpense(
      service,
      amountMinor: BigInt.from(900),
      description: 'Taxi Ride',
      occurredAt: DateTime.utc(2026, 2, 2, 12),
    );
    final categoryId = await service.createCategory(
      name: 'Coffee Beans',
      type: 'expense',
    );
    await _createExpense(
      service,
      amountMinor: BigInt.from(1500),
      description: 'Latte',
      occurredAt: DateTime.utc(2026, 2, 3, 12),
      categoryId: categoryId,
    );
    await _createExpense(
      service,
      amountMinor: BigInt.from(880),
      description: '100% juice',
      occurredAt: DateTime.utc(2026, 2, 4, 12),
    );
    interceptor.reset();

    final coffee = await repository.listTransactionSummaries(
      defaultBookId,
      keyword: ' coffee ',
    );
    expect(
      coffee.map((summary) => summary.description).toSet(),
      {'Morning COFFEE', 'Latte'},
    );
    expect(
      await repository.countTransactionSummaries(
        defaultBookId,
        keyword: 'COFFEE',
      ),
      2,
    );

    final percent = await repository.listTransactionSummaries(
      defaultBookId,
      keyword: '%',
    );
    expect(percent.single.description, '100% juice');
  });
}

Future<void> _createExpense(
  LedgerAppService service, {
  required BigInt amountMinor,
  required String description,
  required DateTime occurredAt,
  String categoryId = '',
}) {
  return service.createExpense(
    expenseAccountId:
        categoryId.isEmpty ? accountKeyFood(defaultBookId) : categoryId,
    fundingAccountId: accountKeyCash(defaultBookId),
    amountMinor: amountMinor,
    description: description,
    occurredAt: occurredAt,
  );
}

class _CountingInterceptor extends QueryInterceptor {
  final List<_ExecutedSelect> selects = [];

  List<_ExecutedSelect> get entryQueries => selects
      .where(
        (select) => select.sql.toLowerCase().contains('transaction_entries'),
      )
      .toList();

  void reset() => selects.clear();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(_ExecutedSelect(statement, List<Object?>.of(args)));
    return super.runSelect(executor, statement, args);
  }
}

class _ExecutedSelect {
  const _ExecutedSelect(this.sql, this.args);

  final String sql;
  final List<Object?> args;
}
