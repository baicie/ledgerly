import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late LedgerAppService app;
  late AiActionPlanStore store;
  late AiActionExecutor executor;
  var now = DateTime.utc(2026, 12, 11, 10);

  setUp(() async {
    now = DateTime.utc(2026, 12, 11, 10);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'exec-device');
    app = LedgerAppService(ledger);
    store = AiActionPlanStore(db, clock: () => now);
    executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: store,
      bookId: defaultBookId,
      clock: () => now,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<EditableTransaction> createLunch({
    String description = '午餐',
    BigInt? amount,
  }) async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: amount ?? BigInt.from(3800),
      description: description,
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    final summary = (await ledger.watchSummariesSync(defaultBookId))
        .firstWhere((item) => item.description == description);
    return (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: summary.id,
    ))!;
  }

  Future<AiActionPlan> updatePlan(
    EditableTransaction target, {
    BigInt? amount,
  }) {
    return store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(
          amount ?? BigInt.from(4200),
        ),
      ),
    );
  }

  test('confirm applies an update through the normal ledger transaction flow',
      () async {
    final target = await createLunch();
    final plan = await updatePlan(target);

    await executor.confirm(plan.id);

    final current = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    expect(current!.amountMinor, BigInt.from(4200));
    expect(current.version, 2);
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.applied,
    );
    final pending = await ledger.listPending(defaultBookId);
    expect(pending, hasLength(1));
    expect(pending.single.operation, 'create');

    await executor.confirm(plan.id);
    final afterDuplicate = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    expect(afterDuplicate!.version, 2);
    expect(await ledger.listPending(defaultBookId), hasLength(1));
  });

  test('changed transaction makes the plan stale and preserves new data',
      () async {
    final target = await createLunch();
    final plan = await updatePlan(target);
    await app.updateExpense(
      transactionId: target.id,
      occurredAt: target.occurredAt,
      version: target.version,
      expenseAccountId: target.categoryAccountId!,
      fundingAccountId: target.accountId!,
      amountMinor: BigInt.from(4000),
      description: target.description,
    );

    await expectLater(
      executor.confirm(plan.id),
      throwsA(
        isA<AiActionException>().having(
          (error) => error.stale,
          'stale',
          isTrue,
        ),
      ),
    );
    final current = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    expect(current!.amountMinor, BigInt.from(4000));
    expect(current.version, 2);
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
  });

  test('synced transactions enqueue an update mutation on confirmation',
      () async {
    final target = await createLunch();
    final pendingCreate = await ledger.listPending(defaultBookId);
    for (final mutation in pendingCreate) {
      await ledger.removePending(mutation.mutationId);
    }
    final plan = await updatePlan(target);

    await executor.confirm(plan.id);

    final pending = await ledger.listPending(defaultBookId);
    expect(pending, hasLength(1));
    expect(pending.single.operation, 'update');
    expect(pending.single.entityId, target.id);
    expect(pending.single.baseVersion, target.version);
  });

  test('expired plan does not write and is marked expired', () async {
    final target = await createLunch();
    final plan = await updatePlan(target);
    now = now.add(const Duration(minutes: 11));

    await expectLater(
      executor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.expired,
    );
    final current = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    expect(current!.amountMinor, BigInt.from(3800));
  });

  test('delete confirmation uses soft delete and a checked version', () async {
    final target = await createLunch();
    final plan = await store.createDeletePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
    );

    await executor.confirm(plan.id);

    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    final pending = await ledger.listPending(defaultBookId);
    expect(
      pending.where(
        (mutation) =>
            mutation.entityId == target.id && mutation.operation == 'delete',
      ),
      hasLength(1),
    );
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.applied,
    );
  });

  test('batch stops when any target changed after preview', () async {
    final first = await createLunch(description: '外卖 A');
    final second = await createLunch(
      description: '外卖 B',
      amount: BigInt.from(4500),
    );
    final patch = AiTransactionPatch(
      categoryAccountId: PatchValue<String>.present(
        accountId(defaultBookId, 'acc_shopping'),
      ),
      categoryName: const PatchValue<String>.present('购物'),
    );
    final plan = await store.createBatchCategoryPlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      targets: [first, second],
      patch: patch,
      categoryName: '购物',
    );
    await app.updateExpense(
      transactionId: second.id,
      occurredAt: second.occurredAt,
      version: second.version,
      expenseAccountId: second.categoryAccountId!,
      fundingAccountId: second.accountId!,
      amountMinor: BigInt.from(4600),
      description: second.description,
    );

    await expectLater(
      executor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    final currentFirst = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: first.id,
    );
    expect(currentFirst!.categoryAccountId, accountKeyFood(defaultBookId));
    expect(currentFirst.version, 1);
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
  });

  test('interrupted executing plan is not replayed after restart', () async {
    final target = await createLunch();
    final plan = await updatePlan(target);
    await store.markExecuting(
      plan.id,
      bookId: defaultBookId,
      executionId: 'old-execution',
      expectedRevision: plan.revision,
    );
    now = now.add(const Duration(minutes: 3));

    await expectLater(
      executor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.failed,
    );
    final current = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    expect(current!.amountMinor, BigInt.from(3800));
  });
}
