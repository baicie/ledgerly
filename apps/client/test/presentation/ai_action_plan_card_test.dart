import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';
import 'package:ledgerly_client/presentation/ai_providers.dart';
import 'package:ledgerly_client/presentation/widgets/ai_action_plan_card.dart';

void main() {
  testWidgets('action plan card previews changes and can be cancelled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'plan-card-device',
    );
    final app = LedgerAppService(ledger);
    await ledger.seedIfEmpty();
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    final summary = (await ledger.watchSummariesSync(defaultBookId)).single;
    final target = (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: summary.id,
    ))!;
    final store = AiActionPlanStore(
      db,
      clock: () => DateTime.utc(2026, 12, 11, 10),
    );
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
      ),
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: store,
      bookId: defaultBookId,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiActionPlanProvider.overrideWith((ref, planId) async => plan),
          aiActionPlanStoreProvider.overrideWithValue(store),
          aiActionExecutorProvider.overrideWithValue(executor),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiActionPlanCard(planId: plan.id),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('修改计划'), findsOneWidget);
    expect(find.textContaining('38.00 → 42.00'), findsOneWidget);
    expect(
      find.byKey(Key('ai-action-plan-confirm-${plan.id}')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(Key('ai-action-plan-cancel-${plan.id}')));
    await tester.pumpAndSettle();

    final cancelled = await store.get(plan.id, bookId: defaultBookId);
    expect(cancelled!.status, AiActionPlanStatus.cancelled);
    final unchanged = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    expect(unchanged!.amountMinor, BigInt.from(3800));
    expect(tester.takeException(), isNull);
  });

  testWidgets('batch plan card can remove one target without writing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'plan-batch-device',
    );
    final app = LedgerAppService(ledger);
    await ledger.seedIfEmpty();
    for (final item in [
      ('午餐', BigInt.from(3800)),
      ('晚餐', BigInt.from(2600)),
    ]) {
      await app.createExpense(
        expenseAccountId: accountKeyFood(defaultBookId),
        fundingAccountId: accountKeyCash(defaultBookId),
        amountMinor: item.$2,
        description: item.$1,
        occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
      );
    }
    final targets = <EditableTransaction>[];
    for (final summary in await ledger.watchSummariesSync(defaultBookId)) {
      targets.add(
        (await ledger.getEditableTransaction(
          bookId: defaultBookId,
          transactionId: summary.id,
        ))!,
      );
    }
    final store = AiActionPlanStore(
      db,
      clock: () => DateTime.utc(2026, 12, 11, 10),
    );
    final plan = await store.createBatchCategoryPlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      targets: targets,
      patch: AiTransactionPatch(
        categoryAccountId: PatchValue<String>.present(
          accountId(defaultBookId, 'acc_shopping'),
        ),
        categoryName: const PatchValue<String>.present('购物'),
      ),
      categoryName: '购物',
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: store,
      bookId: defaultBookId,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiActionPlanProvider.overrideWith((ref, planId) async => plan),
          aiActionPlanStoreProvider.overrideWithValue(store),
          aiActionExecutorProvider.overrideWithValue(executor),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiActionPlanCard(planId: plan.id),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final removeButton = find.byKey(
      Key(
        'ai-action-plan-remove-${plan.id}-${plan.operations.first.transactionId}',
      ),
    );
    expect(removeButton, findsOneWidget);
    await tester.tap(removeButton);
    await tester.pumpAndSettle();

    final updated = await store.get(plan.id, bookId: defaultBookId);
    expect(updated!.operations, hasLength(1));
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('data plan card renders budget changes without transaction data',
      (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'plan-data-device',
    );
    final budgets = LocalBudgetRepository(db);
    final app = LedgerAppService(ledger, budgetRepository: budgets);
    await ledger.seedIfEmpty();
    final store = AiActionPlanStore(
      db,
      clock: () => DateTime.utc(2026, 12, 11, 10),
    );
    const summary = '新增「餐饮预算」：餐饮 ¥1500.00';
    final plan = await store.createDataPlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      type: AiActionType.createBudget,
      summary: summary,
      operations: const [
        AiDataOperation(
          entity: AiDataEntity.budget,
          mutation: AiDataMutation.create,
          summary: summary,
          targetId: 'budget-1',
          after: {
            'name': '餐饮预算',
            'amount_minor': '150000',
            'category_name': '餐饮',
          },
        ),
      ],
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: store,
      bookId: defaultBookId,
      budgetRepository: budgets,
      clock: () => DateTime.utc(2026, 12, 11, 10),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aiActionPlanProvider.overrideWith((ref, planId) async => plan),
          aiActionPlanStoreProvider.overrideWithValue(store),
          aiActionExecutorProvider.overrideWithValue(executor),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiActionPlanCard(planId: plan.id),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('预算 · 新增'), findsOneWidget);
    expect(find.textContaining('金额：1500.00'), findsOneWidget);
    expect(find.text('确认新增'), findsOneWidget);

    final confirmButton = find.byKey(
      Key('ai-action-plan-confirm-${plan.id}'),
    );
    await tester.ensureVisible(confirmButton);
    await tester.tap(confirmButton);
    await tester.pumpAndSettle();

    final applied = await store.get(plan.id, bookId: defaultBookId);
    expect(
      applied!.status,
      AiActionPlanStatus.applied,
      reason: '${applied.status} ${applied.errorMessage}',
    );
    expect(await budgets.list(defaultBookId), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
