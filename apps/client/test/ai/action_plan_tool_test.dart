import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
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
  late LedgerAppService app;
  late AiActionPlanStore store;
  late ChatToolRegistry registry;
  const conversationId = 'conversation-1';
  final clock = DateTime(2026, 12, 11, 10);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'tool-device');
    app = LedgerAppService(ledger);
    store = AiActionPlanStore(db, clock: () => clock);
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: store,
      clock: () => clock,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> createLunch(String description, BigInt amount) {
    return app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: amount,
      description: description,
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
  }

  test('unique target creates a preview plan without writing the ledger',
      () async {
    await createLunch('午餐', BigInt.from(3800));
    final pendingBefore = await ledger.listPending(defaultBookId);

    final execution = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'keyword': '午餐',
        },
        'patch': {'amountYuan': '42.00', 'description': '午餐套餐'},
      },
      conversationId: conversationId,
    );

    expect(execution.actionPlan, isNotNull);
    expect(execution.actionPlan!.type, AiActionType.updateTransaction);
    expect(execution.observation.result['status'], 'action_plan_ready');
    expect(
      execution.observation.result.toString(),
      isNot(contains(execution.actionPlan!.operations.single.transactionId)),
    );
    expect(await ledger.listPending(defaultBookId),
        hasLength(pendingBefore.length));
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(3800),
    );
  });

  test('multiple targets stay ambiguous and can be selected by reference',
      () async {
    await createLunch('午餐 A', BigInt.from(3800));
    await createLunch('午餐 B', BigInt.from(3900));

    final ambiguous = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'keyword': '午餐',
        },
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: conversationId,
    );
    expect(ambiguous.actionPlan, isNull);
    expect(ambiguous.ambiguousCandidates, hasLength(2));
    expect(ambiguous.observation.result['status'], 'ambiguous');
    final candidates =
        ambiguous.observation.result['candidates'] as List<dynamic>;
    final reference = (candidates.first as Map)['reference'] as String;
    expect(candidates.toString(), isNot(contains('id_')));

    await expectLater(
      registry.execute(
        'prepare_transaction_update',
        {
          'selector': {'candidateReference': reference},
          'patch': {'amountYuan': '42.00'},
        },
        conversationId: conversationId,
      ),
      throwsA(isA<ChatToolException>()),
    );

    registry.authorizeCandidate(
      reference,
      conversationId: conversationId,
      tool: 'prepare_transaction_update',
    );
    final selected = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {'candidateReference': reference},
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: conversationId,
    );
    expect(selected.actionPlan, isNotNull);
    expect(selected.actionPlan!.operations, hasLength(1));

    await expectLater(
      registry.execute(
        'prepare_transaction_update',
        {
          'selector': {'candidateReference': reference},
          'patch': {'amountYuan': '42.00'},
        },
        conversationId: 'another-conversation',
      ),
      throwsA(isA<ChatToolException>()),
    );
  });

  test('category-only multi-target request creates one atomic batch plan',
      () async {
    await createLunch('外卖 A', BigInt.from(3200));
    await createLunch('外卖 B', BigInt.from(4500));

    final execution = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-01',
          'to': '2026-12-11',
          'keyword': '外卖',
        },
        'patch': {'categoryName': '购物'},
      },
      conversationId: conversationId,
    );

    expect(execution.actionPlan, isNotNull);
    expect(execution.actionPlan!.type, AiActionType.batchUpdateTransaction);
    expect(execution.actionPlan!.operations, hasLength(2));
    expect(execution.observation.result['confirmation_owner'], 'client');
    expect(execution.observation.result['do_not_reconfirm'], isTrue);
    expect(await ledger.listPending(defaultBookId), hasLength(2));
  });

  test('delete preview never soft-deletes a transaction', () async {
    await createLunch('午餐', BigInt.from(3800));
    final execution = await registry.execute(
      'prepare_transaction_delete',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'amountYuan': '38.00',
        },
      },
      conversationId: conversationId,
    );

    expect(execution.actionPlan!.type, AiActionType.deleteTransaction);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
  });

  test('resolves category, account, date, and description patch locally',
      () async {
    await createLunch('午餐', BigInt.from(3800));
    final execution = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'keyword': '午餐',
          'account': '现金',
        },
        'patch': {
          'occurredAt': '2026-12-09',
          'categoryName': '交通',
          'accountName': '银行卡',
          'description': '打车',
        },
      },
      conversationId: conversationId,
    );

    final patch = execution.actionPlan!.operations.single.patch;
    expect(patch.categoryAccountId.value, accountKeyTransport(defaultBookId));
    expect(patch.accountId.value, accountKeyBank(defaultBookId));
    expect(patch.description.value, '打车');
    expect(patch.occurredAt.value!.day, 9);
    expect(execution.actionPlan!.operations.single.changes, hasLength(4));
  });

  test('wrong account type is rejected during local patch resolution',
      () async {
    await createLunch('午餐', BigInt.from(3800));

    await expectLater(
      registry.execute(
        'prepare_transaction_update',
        {
          'selector': {
            'from': '2026-12-10',
            'to': '2026-12-10',
            'keyword': '午餐',
          },
          'patch': {'accountName': '餐饮'},
        },
        conversationId: conversationId,
      ),
      throwsA(isA<ChatToolException>()),
    );
  });

  test('failed patch resolution does not consume candidate authorization',
      () async {
    await createLunch('午餐 A', BigInt.from(3800));
    await createLunch('午餐 B', BigInt.from(3900));
    final ambiguous = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'keyword': '午餐',
        },
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: conversationId,
    );
    final candidates =
        ambiguous.observation.result['candidates'] as List<dynamic>;
    final reference = (candidates.first as Map)['reference'] as String;
    registry.authorizeCandidate(
      reference,
      conversationId: conversationId,
      tool: 'prepare_transaction_update',
    );

    await expectLater(
      registry.execute(
        'prepare_transaction_update',
        {
          'selector': {'candidateReference': reference},
          'patch': {'accountName': '不存在的账户'},
        },
        conversationId: conversationId,
      ),
      throwsA(isA<ChatToolException>()),
    );

    final selected = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {'candidateReference': reference},
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: conversationId,
    );
    expect(selected.actionPlan, isNotNull);
  });

  test('candidate selected for update cannot be reused for delete', () async {
    await createLunch('午餐 A', BigInt.from(3800));
    await createLunch('午餐 B', BigInt.from(3900));
    final ambiguous = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'keyword': '午餐',
        },
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: conversationId,
    );
    final candidates =
        ambiguous.observation.result['candidates'] as List<dynamic>;
    final reference = (candidates.first as Map)['reference'] as String;
    registry.authorizeCandidate(
      reference,
      conversationId: conversationId,
      tool: 'prepare_transaction_update',
    );

    await expectLater(
      registry.execute(
        'prepare_transaction_delete',
        {
          'selector': {'candidateReference': reference},
        },
        conversationId: conversationId,
      ),
      throwsA(
        isA<ChatToolException>().having(
          (error) => error.message,
          'message',
          contains('当前操作不匹配'),
        ),
      ),
    );
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(2));
  });

  test('allTime selector can reach transactions outside the current month',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '去年午餐',
      occurredAt: DateTime(2025, 1, 1, 12).toUtc(),
    );

    await expectLater(
      registry.execute(
        'prepare_transaction_update',
        {
          'selector': {
            'from': '2026-12-01',
            'to': '2026-12-11',
            'keyword': '去年午餐',
          },
          'patch': {'categoryName': '购物'},
        },
        conversationId: conversationId,
      ),
      throwsA(isA<ChatToolException>()),
    );

    final execution = await registry.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'allTime': true,
          'keyword': '去年午餐',
        },
        'patch': {'categoryName': '购物'},
      },
      conversationId: conversationId,
    );
    expect(execution.actionPlan, isNotNull);
  });
}
