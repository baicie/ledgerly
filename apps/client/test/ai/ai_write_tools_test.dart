import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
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
  late LocalBudgetRepository budgets;
  late LedgerAppService app;
  late AiActionPlanStore store;
  late ChatToolRegistry registry;
  late AiActionExecutor executor;
  const conversationId = 'conversation-1';
  final clock = DateTime(2026, 12, 11, 10);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'write-device');
    budgets = LocalBudgetRepository(db);
    app = LedgerAppService(ledger, budgetRepository: budgets);
    store = AiActionPlanStore(db, clock: () => clock);
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: budgets,
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: store,
      clock: () => clock,
    );
    executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: store,
      bookId: defaultBookId,
      budgetRepository: budgets,
      clock: () => clock,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<AiActionPlan> prepare(
    String tool,
    Map<String, dynamic> arguments,
  ) async {
    final execution = await registry.execute(
      tool,
      arguments,
      conversationId: conversationId,
    );
    final plan = execution.actionPlan;
    expect(plan, isNotNull);
    return plan!;
  }

  Future<AiActionPlan> confirm(AiActionPlan plan) async {
    await executor.confirm(plan.id);
    final applied = await store.get(plan.id, bookId: defaultBookId);
    expect(applied, isNotNull);
    expect(applied!.status, AiActionPlanStatus.applied);
    return applied;
  }

  test('budget create, update, and delete stay local and atomic', () async {
    final create = await prepare('prepare_budget_create', {
      'name': '餐饮预算',
      'amountYuan': '1500.00',
      'categoryName': '餐饮',
    });
    expect(await budgets.list(defaultBookId), isEmpty);
    await confirm(create);

    var records = await budgets.list(defaultBookId);
    expect(records, hasLength(1));
    expect(records.single.id, create.dataOperations.single.targetId);
    expect(records.single.name, '餐饮预算');
    expect(records.single.amountMinor, BigInt.from(150000));

    final update = await prepare('prepare_budget_update', {
      'selector': {'budgetName': '餐饮预算'},
      'patch': {'amountYuan': '1800.00'},
    });
    await confirm(update);
    records = await budgets.list(defaultBookId);
    expect(records.single.id, update.dataOperations.single.targetId);
    expect(records.single.amountMinor, BigInt.from(180000));

    final increase = await prepare('prepare_budget_update', {
      'selector': {'budgetName': '餐饮预算'},
      'patch': {'deltaYuan': '200.00'},
    });
    await confirm(increase);
    records = await budgets.list(defaultBookId);
    expect(records.single.amountMinor, BigInt.from(200000));

    final delete = await prepare('prepare_budget_delete', {
      'selector': {'budgetName': '餐饮预算'},
    });
    await confirm(delete);
    expect(await budgets.list(defaultBookId), isEmpty);
    expect(await ledger.listPending(defaultBookId), isEmpty);
  });

  test('category create and rename queue account mutations', () async {
    final create = await prepare('prepare_category_create', {
      'name': '宠物',
      'type': 'expense',
    });
    expect(await ledger.listPending(defaultBookId), isEmpty);
    await confirm(create);

    var accounts = await ledger.listAccounts(defaultBookId);
    final created = accounts.singleWhere((account) => account.name == '宠物');
    expect(await ledger.listPending(defaultBookId), hasLength(1));

    final update = await prepare('prepare_category_update', {
      'selector': {'name': '宠物', 'type': 'expense'},
      'patch': {'name': '宠物用品'},
    });
    await confirm(update);

    accounts = await ledger.listAccounts(defaultBookId);
    expect(
      accounts.any((account) => account.id == created.id),
      isTrue,
    );
    expect(
      accounts.singleWhere((account) => account.id == created.id).name,
      '宠物用品',
    );
    expect(await ledger.listPending(defaultBookId), hasLength(2));
  });

  test('account create and rename use the existing sync path', () async {
    final create = await prepare('prepare_account_create', {
      'name': '旅行卡',
      'type': 'asset',
    });
    await confirm(create);
    var accounts = await ledger.listAccounts(defaultBookId);
    final created = accounts.singleWhere((account) => account.name == '旅行卡');

    final update = await prepare('prepare_account_update', {
      'selector': {'accountName': '旅行卡'},
      'patch': {'name': '旅行账户'},
    });
    await confirm(update);
    accounts = await ledger.listAccounts(defaultBookId);
    expect(
      accounts.singleWhere((account) => account.id == created.id).name,
      '旅行账户',
    );
    expect(await ledger.listPending(defaultBookId), hasLength(2));
  });

  test('transaction create plan writes through the normal ledger flow',
      () async {
    final plan = await prepare('prepare_transaction_create', {
      'occurredAt': '2026-12-10',
      'amountYuan': '38.00',
      'description': '午餐',
      'kind': 'expense',
      'categoryName': '餐饮',
      'accountName': '银行卡',
    });
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    await confirm(plan);

    final transactions = await ledger.watchSummariesSync(defaultBookId);
    expect(transactions, hasLength(1));
    expect(transactions.single.amountMinor, BigInt.from(3800));
    expect(transactions.single.description, '午餐');
    expect(await ledger.listPending(defaultBookId), hasLength(1));
  });

  test('budget snapshot changes mark the plan stale', () async {
    final create = await prepare('prepare_budget_create', {
      'name': '总预算',
      'amountYuan': '2000.00',
      'allExpenses': true,
    });
    await confirm(create);
    var record = (await budgets.list(defaultBookId)).single;

    final update = await prepare('prepare_budget_update', {
      'selector': {'budgetName': '总预算'},
      'patch': {'amountYuan': '2200.00'},
    });
    await budgets.update(
      id: record.id,
      bookId: defaultBookId,
      name: record.name,
      amountMinor: BigInt.from(210000),
      categoryAccountId: record.categoryAccountId,
    );

    await expectLater(
      executor.confirm(update.id),
      throwsA(isA<AiActionException>()),
    );
    record = (await budgets.list(defaultBookId)).single;
    expect(record.amountMinor, BigInt.from(210000));
    expect(
      (await store.get(update.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
  });

  test('remote budget mode refuses local AI budget writes', () async {
    final remoteRegistry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: budgets,
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: store,
      budgetWritesEnabled: false,
      clock: () => clock,
    );
    await expectLater(
      remoteRegistry.execute(
        'prepare_budget_create',
        {
          'name': '总预算',
          'amountYuan': '1000.00',
          'allExpenses': true,
        },
        conversationId: conversationId,
      ),
      throwsA(
        isA<ChatToolException>().having(
          (error) => error.message,
          'message',
          contains('远端预算'),
        ),
      ),
    );
    expect(await budgets.list(defaultBookId), isEmpty);
  });

  test('existing budget plan cannot execute after switching to remote mode',
      () async {
    final plan = await prepare('prepare_budget_create', {
      'name': '总预算',
      'amountYuan': '1000.00',
      'allExpenses': true,
    });
    final remoteExecutor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: store,
      bookId: defaultBookId,
      budgetRepository: budgets,
      localBudgetWritesEnabled: false,
      clock: () => clock,
    );

    await expectLater(
      remoteExecutor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    expect(await budgets.list(defaultBookId), isEmpty);
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.failed,
    );
  });

  test('concurrent budget insert is rejected during execution', () async {
    final plan = await prepare('prepare_budget_create', {
      'name': '餐饮预算',
      'amountYuan': '1000.00',
      'categoryName': '餐饮',
    });
    await budgets.insert(
      bookId: defaultBookId,
      name: '另一个餐饮预算',
      amountMinor: BigInt.from(90000),
      categoryAccountId: accountKeyFood(defaultBookId),
    );

    await expectLater(
      executor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    expect(await budgets.list(defaultBookId), hasLength(1));
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
  });
}
