import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat/turn_intent.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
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
  late ChatRepository chats;
  late AiActionPlanStore plans;
  late FakeAiChatClient client;
  final clock = DateTime.utc(2026, 12, 11, 10);

  const baseSettings = AiSettings(
    apiKey: 'sk-test',
    baseUrl: 'https://api.deepseek.com',
    model: 'strict-preflight-test',
    autoGenerate: true,
  );

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger =
        LedgerRepository(db, deviceIdLoader: () async => 'preflight-device');
    app = LedgerAppService(ledger);
    chats = ChatRepository(db);
    plans = AiActionPlanStore(db, clock: () => clock);
    client = FakeAiChatClient();
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<EditableTransaction> createLunch({
    BigInt? amountMinor,
    String description = '午餐',
  }) async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: amountMinor ?? BigInt.from(3800),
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

  ChatToolRegistry registry({ChatToolRegistry? override}) {
    return override ??
        ChatToolRegistry(
          ledgerRepository: ledger,
          budgetRepository: LocalBudgetRepository(db),
          recurringRepository: LocalRecurringRepository(db),
          bookId: defaultBookId,
          planStore: plans,
          clock: () => clock,
        );
  }

  AiActionExecutor executor() {
    return AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      clock: () => clock,
    );
  }

  ChatService service({
    required ChatToolRegistry tools,
    AiAutoPlanExecutor? autoExecutePlan,
  }) {
    return ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: tools,
      autoExecutePlan: autoExecutePlan,
      clock: () => clock,
    );
  }

  AiAutoPlanExecutor countedAuto(
    AiActionExecutor actionExecutor,
    void Function() onCall,
  ) {
    return (plan) async {
      onCall();
      await actionExecutor.confirm(plan.id, autonomous: true);
      return (await plans.get(plan.id, bookId: defaultBookId))!;
    };
  }

  test('deleted target fails strict preflight without card or auto execution',
      () async {
    final target = await createLunch();
    final deletingRegistry = _DeletingRegistry(
      ledgerRepo: ledger,
      budgetRepo: LocalBudgetRepository(db),
      recurringRepo: LocalRecurringRepository(db),
      targetBookId: defaultBookId,
      planStoreArg: plans,
      clockArg: () => clock,
    );
    var autoCalls = 0;
    final chat = service(
      tools: registry(override: deletingRegistry),
      autoExecutePlan: countedAuto(executor(), () => autoCalls += 1),
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_update","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10","keyword":"午餐"},"patch":{"amountYuan":"42.00"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"我已将午餐金额改为42元，已写入账本。"}',
      );
    };

    final result = await chat.sendMessage(
      bookId: defaultBookId,
      text: '把午餐金额改为 42 元',
      settings: baseSettings.copyWith(
        reasoningLevel: AiReasoningLevel.strict,
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoCalls, 0);
    expect(result.structured.actionPlanIds, isEmpty);
    expect(result.structured.actionPlanId, isNull);
    expect(result.assistantMessage.content, isNot(contains('已写入')));
    expect(result.assistantMessage.content, contains('没有写入'));
    final stored = await plans.listForConversation(
      result.conversation.id,
      bookId: defaultBookId,
    );
    expect(stored, hasLength(1));
    expect(stored.single.status, AiActionPlanStatus.stale);
    final messages = await chats.messages(result.conversation.id);
    expect(
      messages.any(
        (message) =>
            message.role == ChatMessageRole.tool &&
            message.content.contains('preflight_failed'),
      ),
      isTrue,
    );
    expect(client.requests.last.userPrompt, contains('preflight_failed'));
    expect(client.requests.last.userPrompt, isNot(contains(target.id)));
    final untouched = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
      includeDeleted: true,
    );
    expect(untouched!.amountMinor, BigInt.from(3800));
  });

  test('changing a 12000 yuan transaction to 42 is never autonomous', () async {
    await createLunch(amountMinor: BigInt.from(1200000));
    var autoCalls = 0;
    final chat = service(
      tools: registry(),
      autoExecutePlan: countedAuto(executor(), () => autoCalls += 1),
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_update","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10","keyword":"午餐"},"patch":{"amountYuan":"42.00"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"我已将午餐金额改为42元，已写入账本。"}',
      );
    };

    final result = await chat.sendMessage(
      bookId: defaultBookId,
      text: '把午餐金额改为 42 元',
      settings: baseSettings.copyWith(
        reasoningLevel: AiReasoningLevel.strict,
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoCalls, 0);
    expect(result.structured.actionPlanIds, hasLength(1));
    expect(result.assistantMessage.content, isNot(contains('已写入')));
    final stored = await plans.listForConversation(
      result.conversation.id,
      bookId: defaultBookId,
    );
    expect(stored.single.status, AiActionPlanStatus.awaitingConfirmation);
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(1200000),
    );
  });

  test('fast mode rejects multi-target batches for all levels of policy',
      () async {
    await createLunch(description: '午餐一');
    await createLunch(
      description: '午餐二',
      amountMinor: BigInt.from(4200),
    );
    final beforeCategories = {
      for (final transaction in await ledger.watchSummariesSync(defaultBookId))
        transaction.id: transaction.categoryName,
    };
    expect(beforeCategories, hasLength(2));
    var autoCalls = 0;
    final chat = service(
      tools: registry(),
      autoExecutePlan: countedAuto(executor(), () => autoCalls += 1),
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_update","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10"},"patch":{"categoryName":"交通"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已批量把午餐改为交通，已写入账本。"}',
      );
    };

    final result = await chat.sendMessage(
      bookId: defaultBookId,
      text: '把这两笔午餐改成交通',
      settings: baseSettings.copyWith(
        reasoningLevel: AiReasoningLevel.fast,
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoCalls, 0);
    expect(result.structured.actionPlanIds, isEmpty);
    expect(result.assistantMessage.content, isNot(contains('已写入')));
    final stored = await plans.listForConversation(
      result.conversation.id,
      bookId: defaultBookId,
    );
    expect(stored.single.status, AiActionPlanStatus.failed);
    final afterCategories = await ledger.watchSummariesSync(defaultBookId);
    expect(afterCategories, hasLength(2));
    for (final transaction in afterCategories) {
      expect(
        transaction.categoryName,
        beforeCategories[transaction.id],
      );
    }
  });

  test('preflight passes then a concurrent change is marked stale on confirm',
      () async {
    final target = await createLunch();
    final plan = await plans.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: target,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
      ),
    );
    final actionExecutor = executor();
    final checked = await actionExecutor.preflight(plan);
    expect(checked.allowed, isTrue);

    await ledger.softDeleteTransaction(target.id, defaultBookId);
    await expectLater(
      actionExecutor.confirm(plan.id),
      throwsA(
        isA<AiActionException>()
            .having((error) => error.stale, 'stale', isTrue),
      ),
    );
    expect(
      (await plans.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
    final untouched = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
      includeDeleted: true,
    );
    expect(untouched!.amountMinor, BigInt.from(3800));
  });

  test('biometric threshold and manual confirmation boundaries stay strict',
      () async {
    const limits = AiPolicyLimits(requireBiometricAboveMinor: 500000);
    expect(
      planRequiresBiometricConfirmation(
        const _FakePlan(amountMinor: 500001),
        limits,
      ),
      isTrue,
    );
    expect(
      planRequiresBiometricConfirmation(
        const _FakePlan(amountMinor: 500000),
        limits,
      ),
      isFalse,
    );

    const restoreIntent = TurnIntent(
      kind: TurnIntentKind.write,
      effectiveText: '恢复那笔午餐',
    );
    final restore = ActionPolicy(
      autonomous: true,
      policy: const AiPolicyLimits(),
    ).decide(
      restoreIntent,
      const _FakePlan(
        typeWireName: 'restore_transaction',
        typeName: 'restoreTransaction',
      ),
    );
    expect(restore.allowed, isFalse);
    expect(restore.autoExecute, isFalse);

    const merchantIntent = TurnIntent(
      kind: TurnIntentKind.write,
      effectiveText: '更新商户规则',
    );
    final merchant = ActionPolicy(
      autonomous: true,
      policy: const AiPolicyLimits(allowUpdateBudget: true),
    ).decide(
      merchantIntent,
      const _FakePlan(
        typeWireName: 'update_merchant_rule',
        typeName: 'updateMerchantRule',
      ),
    );
    expect(merchant.allowed, isFalse);
    expect(merchant.autoExecute, isFalse);
  });
}

class _DeletingRegistry extends ChatToolRegistry {
  _DeletingRegistry({
    required LedgerRepository ledgerRepo,
    required LocalBudgetRepository budgetRepo,
    required LocalRecurringRepository recurringRepo,
    required String targetBookId,
    AiActionPlanStore? planStoreArg,
    DateTime Function()? clockArg,
  })  : _ledger = ledgerRepo,
        super(
          ledgerRepository: ledgerRepo,
          budgetRepository: budgetRepo,
          recurringRepository: recurringRepo,
          bookId: targetBookId,
          planStore: planStoreArg,
          clock: clockArg,
        );

  final LedgerRepository _ledger;

  @override
  Future<ChatToolExecution> execute(
    String tool,
    Map<String, dynamic> arguments, {
    String? conversationId,
    String? turnId,
    bool activateLowRiskMemory = false,
  }) async {
    final execution = await super.execute(
      tool,
      arguments,
      conversationId: conversationId,
      turnId: turnId,
      activateLowRiskMemory: activateLowRiskMemory,
    );
    final plan = execution.actionPlan;
    if (tool == 'prepare_transaction_update' && plan != null) {
      for (final operation in plan.operations) {
        await _ledger.softDeleteTransaction(
          operation.transactionId,
          bookId,
        );
      }
    }
    return execution;
  }
}

class _FakePlan implements AiActionPlanLike, AiActionPlanPolicyView {
  const _FakePlan({
    this.typeWireName = 'update_transaction',
    this.typeName = 'updateTransaction',
    this.amountMinor = 0,
  });

  @override
  final String typeWireName;

  @override
  final String typeName;

  @override
  int get targetCount => 1;

  @override
  bool get isDestructive => false;

  @override
  final int amountMinor;
}
