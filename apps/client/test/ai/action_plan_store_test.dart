import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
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
  var now = DateTime.utc(2026, 12, 11, 10);
  var sequence = 0;

  setUp(() async {
    now = DateTime.utc(2026, 12, 11, 10);
    sequence = 0;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'plan-device');
    app = LedgerAppService(ledger);
    store = AiActionPlanStore(
      db,
      idGenerator: () => 'plan-${++sequence}',
      clock: () => now,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<EditableTransaction> createLunch({
    String description = '午餐',
  }) async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: description,
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    final target = (await ledger.watchSummariesSync(defaultBookId)).single;
    return (await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    ))!;
  }

  test('creates, reads, expires, and applies a local update plan', () async {
    final target = await createLunch();
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
        description: const PatchValue<String?>.present(null),
      ),
    );

    expect(plan.status, AiActionPlanStatus.awaitingConfirmation);
    expect(plan.operations.single.baseVersion, target.version);
    expect(plan.toModelJson().toString(), isNot(contains(target.id)));
    expect(plan.toModelJson().toString(), isNot(contains(plan.id)));
    expect(plan.toModelJson()['confirmation_owner'], 'client');

    final loaded = await store.get(plan.id, bookId: defaultBookId);
    expect(loaded, isNotNull);
    expect(loaded!.operations.single.changes, hasLength(2));
    final next = loaded.operations.single.patch.apply(target);
    expect(next.amountMinor, BigInt.from(4200));
    expect(next.description, isNull);

    expect(
      await store.markExecuting(
        plan.id,
        bookId: defaultBookId,
        executionId: 'execution-1',
        expectedRevision: plan.revision,
      ),
      isTrue,
    );
    await store.markApplied(plan.id, bookId: defaultBookId);
    final applied = await store.get(plan.id, bookId: defaultBookId);
    expect(applied!.status, AiActionPlanStatus.applied);
    expect(applied.appliedAt, isNotNull);
  });

  test('reuses an identical unresolved plan in the same conversation',
      () async {
    final target = await createLunch();
    final patch = AiTransactionPatch(
      amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
    );
    final first = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: patch,
    );
    final second = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: patch,
    );

    expect(second.id, first.id);
    expect(
      await store.listForConversation(
        'conversation-1',
        bookId: defaultBookId,
      ),
      hasLength(1),
    );
  });

  test('marks an unconfirmed plan expired after its TTL', () async {
    final target = await createLunch();
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
      ),
    );

    now = now.add(const Duration(minutes: 11));
    final loaded = await store.get(plan.id, bookId: defaultBookId);
    expect(loaded!.status, AiActionPlanStatus.expired);
  });

  test('cancels only awaiting plans and keeps plans book-scoped', () async {
    final target = await createLunch();
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: const AiTransactionPatch(
        description: PatchValue<String?>.present('晚餐'),
      ),
    );

    expect(await store.get(plan.id, bookId: 'other-book'), isNull);
    await store.cancel(plan.id, bookId: defaultBookId);
    expect(
      (await store.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.cancelled,
    );
  });

  test('corrupt plan JSON is never returned for execution', () async {
    final target = await createLunch();
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: const AiTransactionPatch(
        description: PatchValue<String?>.present('晚餐'),
      ),
    );
    await db.customStatement(
      "UPDATE ai_action_plans SET plan_json = '{\"broken\":true}' WHERE id = ?",
      [plan.id],
    );

    expect(await store.get(plan.id, bookId: defaultBookId), isNull);
  });

  test('batch plan can remove one target before confirmation', () async {
    await createLunch();
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(2600),
      description: '晚餐',
      occurredAt: DateTime(2026, 12, 10, 19).toUtc(),
    );
    final summaries = await ledger.watchSummariesSync(defaultBookId);
    final targets = <EditableTransaction>[];
    for (final summary in summaries) {
      targets.add(
        (await ledger.getEditableTransaction(
          bookId: defaultBookId,
          transactionId: summary.id,
        ))!,
      );
    }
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

    final updated = await store.removeOperation(
      planId: plan.id,
      transactionId: targets.first.id,
      bookId: defaultBookId,
    );

    expect(updated.operations, hasLength(1));
    expect(updated.type, AiActionType.updateTransaction);
    expect(updated.summary, contains('1 笔'));
    expect(updated.revision, plan.revision + 1);
    expect(
      await store.markExecuting(
        plan.id,
        bookId: defaultBookId,
        executionId: 'stale-execution',
        expectedRevision: plan.revision,
      ),
      isFalse,
    );
    final stored = await store.get(plan.id, bookId: defaultBookId);
    expect(stored!.operations, hasLength(1));
  });

  test('model-facing plan JSON truncates transaction text', () async {
    final longDescription = List.filled(200, '长').join();
    final target = await createLunch(description: longDescription);
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
      ),
    );

    final publicJson = jsonEncode(plan.toModelJson());
    expect(publicJson, isNot(contains(longDescription)));
    expect(publicJson, contains('…'));
  });

  test('plans older than the retention window are deleted locally', () async {
    final target = await createLunch();
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: const AiTransactionPatch(
        description: PatchValue<String?>.present('晚餐'),
      ),
    );
    now = now.add(const Duration(days: 31));

    expect(await store.deleteOldPlans(bookId: defaultBookId), 1);
    expect(await store.get(plan.id, bookId: defaultBookId), isNull);
  });

  test('markApplied fails when the plan row was removed', () async {
    final target = await createLunch();
    final plan = await store.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: const AiTransactionPatch(
        description: PatchValue<String?>.present('晚餐'),
      ),
    );
    await store.markExecuting(
      plan.id,
      bookId: defaultBookId,
      executionId: 'execution-1',
      expectedRevision: plan.revision,
    );
    await store.deleteForBook(defaultBookId);

    expect(await store.markApplied(plan.id, bookId: defaultBookId), isFalse);
  });
}
