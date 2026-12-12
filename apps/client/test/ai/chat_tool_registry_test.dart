import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late ChatToolRegistry registry;
  final clock = DateTime(2026, 12, 11, 10);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'tool-device');
    await ledger.seedIfEmpty();
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      clock: () => clock,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('summary computes monthly trend and previous-category deltas locally',
      () async {
    final app = LedgerAppService(ledger);
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(1000),
      description: '上月午餐',
      occurredAt: DateTime(2026, 11, 30, 12).toUtc(),
    );
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '本月午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );

    final execution = await registry.execute(
      'get_period_summary',
      {
        'from': '2026-12-01',
        'to': '2026-12-11',
        'comparePrevious': true,
      },
    );
    final result = execution.observation.result;
    final totals = result['totals'] as Map<String, Object?>;
    final months = result['by_month'] as List;
    final changes = result['expense_category_changes'] as List;

    expect(totals['expense'], '38.00');
    expect(months, hasLength(1));
    expect((months.single as Map)['month'], '2026-12');
    expect((changes.single as Map)['previous'], '10.00');
    expect((changes.single as Map)['delta'], '28.00');
    expect(
      execution.sources.single.facts
          .firstWhere((fact) => fact.label == '支出')
          .value,
      '38.00',
    );
  });

  test('navigation tool returns only safe filter conditions', () async {
    final execution = await registry.execute(
      'open_transactions',
      {
        'from': '2026-12-01',
        'to': '2026-12-11',
        'category': '餐饮',
        'keyword': '午餐',
      },
    );

    expect(execution.action?.type, 'open_transactions');
    expect(execution.action?.filters['category'], '餐饮');
    expect(execution.observation.result.toString(), isNot(contains('book_')));
    expect(
      execution.observation.result.toString(),
      isNot(contains('acc_food')),
    );
  });

  test('unknown tools are rejected before touching the ledger', () async {
    expect(
      () => registry.execute('run_sql', {'sql': 'delete from transactions'}),
      throwsA(isA<ChatToolException>()),
    );
  });

  test('allTime query bypasses the default month window', () async {
    final app = LedgerAppService(ledger);
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(1000),
      description: '上月午餐',
      occurredAt: DateTime(2026, 11, 30, 12).toUtc(),
    );
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '本月午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );

    final execution = await registry.execute(
      'list_transactions',
      {'allTime': true, 'keyword': '午餐', 'limit': 50},
    );

    expect(execution.observation.result['matched_count'], 2);
    expect(execution.observation.result['listed_count'], 2);
    expect(execution.observation.result['truncated'], isFalse);
  });
}
