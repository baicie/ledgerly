import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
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
  late ChatService service;

  const settings = AiSettings(
    apiKey: 'sk-test',
    baseUrl: 'https://api.deepseek.com',
    model: 'deepseek-v4-flash',
    autoGenerate: true,
  );
  final clock = DateTime(2026, 12, 11, 10);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'chat-device');
    app = LedgerAppService(ledger);
    chats = ChatRepository(db);
    plans = AiActionPlanStore(db, clock: () => clock);
    client = FakeAiChatClient();
    service = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      clock: () => clock,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  test('executes a local query, returns sources, and persists no mutation',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    final transaction = (await ledger.watchSummariesSync(defaultBookId)).single;
    final pendingBefore = await ledger.listPending(defaultBookId);

    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"get_period_summary","arguments":{"from":"2026-12-01","to":"2026-12-11"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"本月支出为 38.00 元，主要是餐饮。"}',
        promptTokens: 20,
        completionTokens: 12,
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '这个月花了多少钱',
      settings: settings,
      pageContext: ChatPageContext(
        source: ChatEntrySource.feed,
        periodStart: DateTime(2026, 12, 1),
        periodEnd: DateTime(2026, 12, 11),
        periodLabel: '2026年12月',
      ),
    );

    expect(client.requests, hasLength(2));
    expect(client.requests.first.userPrompt, isNot(contains(defaultBookId)));
    expect(client.requests.first.userPrompt, isNot(contains(transaction.id)));
    expect(client.requests.last.userPrompt, isNot(contains(transaction.id)));
    expect(client.requests.last.userPrompt,
        isNot(contains(accountKeyFood(defaultBookId))));
    expect(result.assistantMessage.content, contains('38.00'));
    expect(result.structured.sources, isNotEmpty);
    expect(
      result.structured.sources.first.facts
          .firstWhere((fact) => fact.label == '支出')
          .value,
      '38.00',
    );

    final messages = await chats.messages(result.conversation.id);
    expect(
      messages.map((message) => message.role),
      [ChatMessageRole.user, ChatMessageRole.tool, ChatMessageRole.assistant],
    );
    final pendingAfter = await ledger.listPending(defaultBookId);
    expect(pendingAfter, hasLength(pendingBefore.length));
  });

  test('draft_transaction returns a prefilled draft without writing the ledger',
      () async {
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"draft_transaction","arguments":{"occurredAt":"2026-12-10","amount":"38.00","description":"午餐","categoryName":"餐饮","accountName":"银行卡"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已生成午餐草稿，请在确认页核对后再保存。"}',
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '昨天午餐 38 元，银行卡支付',
      settings: settings,
    );

    final draft = result.structured.draft;
    expect(draft, isNotNull);
    expect(draft!.amountMinor, BigInt.from(3800));
    expect(draft.description, '午餐');
    expect(draft.categoryId, accountKeyFood(defaultBookId));
    expect(draft.accountId, accountKeyBank(defaultBookId));
    expect(draft.warnings, isEmpty);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    expect(await ledger.listPending(defaultBookId), isEmpty);
  });

  test('rejects chat without a configured model key', () async {
    expect(
      () => service.sendMessage(
        bookId: defaultBookId,
        text: '这个月花了多少钱',
        settings: AiSettings.unset,
      ),
      throwsA(isA<ChatException>()),
    );
    expect(client.requests, isEmpty);
  });

  test('prepare tool returns a local action plan without writing the ledger',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    final pendingBefore = await ledger.listPending(defaultBookId);
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_update","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10","keyword":"午餐"},"patch":{"amountYuan":"42.00"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已生成修改预览，请确认后执行。"}',
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '把昨天 38 元午餐改成 42 元',
      settings: settings,
    );

    expect(result.structured.actionPlanId, isNotNull);
    final plan = await plans.get(
      result.structured.actionPlanId!,
      bookId: defaultBookId,
    );
    expect(plan, isNotNull);
    expect(plan!.status, AiActionPlanStatus.awaitingConfirmation);
    expect(await ledger.listPending(defaultBookId),
        hasLength(pendingBefore.length));
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(3800),
    );
  });

  test('keeps a recoverable local conversation when the model call fails',
      () async {
    client.completeHandler = (request) async {
      throw const AiChatException('网络不可用');
    };

    try {
      await service.sendMessage(
        bookId: defaultBookId,
        text: '这个月花了多少钱',
        settings: settings,
      );
      fail('expected ChatException');
    } on ChatException catch (error) {
      expect(error.message, '网络不可用');
      expect(error.conversationId, isNotNull);
      final conversation = await chats.conversation(
        error.conversationId!,
        bookId: defaultBookId,
      );
      expect(conversation, isNotNull);
      final messages = await chats.messages(error.conversationId!);
      expect(messages.single.role, ChatMessageRole.user);
    }
  });

  test('never reuses a conversation from another book', () async {
    final other = await chats.createConversation(
      bookId: 'another-book',
      title: '其他账本',
    );

    expect(
      () => service.sendMessage(
        bookId: defaultBookId,
        text: '继续',
        settings: settings,
        conversationId: other.id,
      ),
      throwsA(
        isA<ChatException>().having(
          (error) => error.message,
          'message',
          contains('不属于当前账本'),
        ),
      ),
    );
    expect(client.requests, isEmpty);
  });

  test('stops after twelve tool rounds', () async {
    client.completeHandler = (request) async {
      if (client.requests.length < 13) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"get_period_summary","arguments":{"from":"2026-12-01","to":"2026-12-11"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已根据本地数据完成回答。"}',
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '查几次',
      settings: settings,
    );

    expect(client.requests, hasLength(13));
    expect(client.requests[12].systemPrompt, contains('工具额度已用完'));
    expect(result.structured.toolNames, ['get_period_summary']);
    final messages = await chats.messages(result.conversation.id);
    expect(
      messages.where((message) => message.role == ChatMessageRole.tool),
      hasLength(12),
    );
  });

  test('retries once when the model asks permission instead of calling a tool',
      () async {
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '{"type":"final","message":"请允许我先查询本月流水，确认后才能回答。"}',
        );
      }
      if (client.requests.length == 2) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"get_period_summary","arguments":{"from":"2026-12-01","to":"2026-12-11"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"本月支出为 0.00 元。"}',
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '这个月花了多少钱',
      settings: settings,
    );

    expect(client.requests, hasLength(3));
    expect(
      client.requests[1].userPrompt,
      contains('上一次回答错误地请求了许可'),
    );
    expect(result.structured.toolNames, contains('get_period_summary'));
    expect(result.assistantMessage.content, contains('0.00'));
  });

  test('autonomous mode applies a prepared plan before the final answer',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        await executor.confirm(plan.id);
        return (await plans.get(plan.id, bookId: defaultBookId))!;
      },
      clock: () => clock,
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
        text: '{"type":"final","message":"已将午餐从 38.00 元改为 42.00 元。"}',
      );
    };

    final result = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '把午餐改成 42 元',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(result.structured.autoExecuted, isEmpty);
    expect(result.structured.actionPlanIds, isEmpty);
    final plansInConversation = await plans.listForConversation(
      result.conversation.id,
      bookId: defaultBookId,
    );
    expect(plansInConversation, hasLength(1));
    expect(plansInConversation.single.status, AiActionPlanStatus.applied);
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(4200),
    );
    final messages = await chats.messages(result.conversation.id);
    expect(
      messages
          .where((message) => message.role == ChatMessageRole.assistant)
          .length,
      greaterThanOrEqualTo(2),
    );
    expect(
      messages.any(
        (message) =>
            message.role == ChatMessageRole.assistant &&
            message.structured.actionPlanId != null &&
            message.structured.autoExecuted.isNotEmpty,
      ),
      isTrue,
    );
  });

  test('autonomous mode never auto-saves the confirmation-only draft tool',
      () async {
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"draft_transaction","arguments":{"occurredAt":"2026-12-10","amount":"38.00","description":"午餐","categoryName":"餐饮","accountName":"银行卡"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"草稿已生成，请核对后记账。"}',
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '昨天午餐 38 元，银行卡支付',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(result.structured.draft, isNotNull);
    expect(result.structured.autoExecuted, isEmpty);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
  });

  test(
      'affirmative reply after a plan does not create another plan or call '
      'the model', () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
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
        text: '{"type":"final","message":"已生成修改预览，请在卡片确认。"}',
      );
    };
    final first = await service.sendMessage(
      bookId: defaultBookId,
      text: '把午餐改成 42 元',
      settings: settings,
    );
    final requestsAfterFirst = client.requests.length;

    final second = await service.sendMessage(
      bookId: defaultBookId,
      text: '可以',
      settings: settings,
      conversationId: first.conversation.id,
    );

    expect(client.requests.length, requestsAfterFirst);
    expect(
      second.assistantMessage.content,
      contains('计划卡片确认'),
    );
    final plansForConversation = await plans.listForConversation(
      first.conversation.id,
      bookId: defaultBookId,
    );
    expect(plansForConversation, hasLength(1));
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(3800),
    );
  });

  test('one turn exposes every plan generated by the agent', () async {
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_budget_create","arguments":{"name":"总预算","amountYuan":"2000.00","allExpenses":true}}
''',
        );
      }
      if (client.requests.length == 2) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_category_create","arguments":{"name":"宠物","type":"expense"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已生成预算和分类两个计划。"}',
      );
    };

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '加一个总预算 2000，再建一个宠物分类',
      settings: settings,
    );

    expect(result.structured.actionPlanIds, hasLength(2));
    expect(result.structured.actionPlanId, isNotNull);
    expect(
      await LocalBudgetRepository(db).list(defaultBookId),
      isEmpty,
    );
    final accounts = await ledger.listAccounts(defaultBookId);
    expect(accounts.any((account) => account.name == '宠物'), isFalse);
  });

  test('autonomous mode does not execute a mutation for a read-only question',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    var autoExecutions = 0;
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        autoExecutions += 1;
        return plan;
      },
      clock: () => clock,
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_delete","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10","keyword":"午餐"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"需要你明确确认删除。"}',
      );
    };

    final result = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '这个月午餐花了多少',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoExecutions, 0);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(result.structured.actionPlanIds, hasLength(1));
    final conversationPlans = await plans.listForConversation(
      result.conversation.id,
      bookId: defaultBookId,
    );
    expect(
      conversationPlans.single.status,
      AiActionPlanStatus.awaitingConfirmation,
    );
  });

  test('autonomous mode keeps destructive changes behind the plan card',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    var autoExecutions = 0;
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        autoExecutions += 1;
        return plan;
      },
      clock: () => clock,
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_delete","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10","keyword":"午餐"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已生成删除计划，请在卡片确认。"}',
      );
    };

    final result = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '帮我删除午餐这笔',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoExecutions, 0);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(result.structured.actionPlanIds, hasLength(1));
  });

  test('hypothetical write question does not auto-apply a plan', () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    var autoExecutions = 0;
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        autoExecutions += 1;
        return plan;
      },
      clock: () => clock,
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
        text: '{"type":"final","message":"这是假设分析，未修改账本。"}',
      );
    };

    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '请分析如果把午餐改成 42 元会怎样',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoExecutions, 0);
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(3800),
    );
  });

  test('negated write request never auto-applies a plan', () async {
    var autoExecutions = 0;
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        autoExecutions += 1;
        return plan;
      },
      clock: () => clock,
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已生成草稿，但不会自动保存。"}',
      );
    };

    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '帮我记一笔午餐 38 元，但先不保存',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoExecutions, 0);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
  });

  test('budget request cannot auto-create an unrelated transaction', () async {
    var autoExecutions = 0;
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        autoExecutions += 1;
        return plan;
      },
      clock: () => clock,
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"2000.00","description":"预算","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"没有执行与预算请求不匹配的交易计划。"}',
      );
    };

    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '新增预算 2000 元',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoExecutions, 0);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
  });

  test('budget action cannot auto-update an unrelated transaction', () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    var autoExecutions = 0;
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        autoExecutions += 1;
        return plan;
      },
      clock: () => clock,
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
        text: '{"type":"final","message":"没有执行与预算请求不匹配的交易计划。"}',
      );
    };

    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '把预算改成 2000 元',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(autoExecutions, 0);
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(3800),
    );
  });

  test('autonomous mode creates a transaction from an explicit write request',
      () async {
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        await executor.confirm(plan.id);
        return (await plans.get(plan.id, bookId: defaultBookId))!;
      },
      clock: () => clock,
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已记下 38.00 元午餐。"}',
      );
    };

    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '帮我记一笔午餐 38 元，银行卡支付',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(
      (await ledger.watchSummariesSync(defaultBookId)).single.amountMinor,
      BigInt.from(3800),
    );
  });

  test('repeated identical create plans do not duplicate the transaction',
      () async {
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        await executor.confirm(plan.id);
        return (await plans.get(plan.id, bookId: defaultBookId))!;
      },
      clock: () => clock,
    );
    const createPayload = '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''';
    client.completeHandler = (request) async {
      if (client.requests.length <= 2) {
        return AiChatResult(text: createPayload);
      }
      return const AiChatResult(
        text: '{"type":"final","message":"午餐已记录。"}',
      );
    };

    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '帮我记一笔午餐 38 元，银行卡支付',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );

    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
  });

  test('an applied create plan is not reused in a later user turn', () async {
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => clock,
      ),
      autoExecutePlan: (plan) async {
        await executor.confirm(plan.id);
        return (await plans.get(plan.id, bookId: defaultBookId))!;
      },
      clock: () => clock,
    );
    const createPayload = '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''';
    client.completeHandler = (request) async {
      if (client.requests.length.isOdd) {
        return AiChatResult(text: createPayload);
      }
      return const AiChatResult(
        text: '{"type":"final","message":"午餐已记录。"}',
      );
    };

    final first = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '帮我记一笔午餐 38 元，银行卡支付',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );
    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '再记一笔同样的午餐',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
      conversationId: first.conversation.id,
    );

    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(2));
  });

  test('autonomous mode resumes candidate selection and auto-executes',
      () async {
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3900),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 13).toUtc(),
    );
    final registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: plans,
      clock: () => clock,
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    final autonomous = ChatService(
      chatRepository: chats,
      chatClient: client,
      toolRegistry: registry,
      autoExecutePlan: (plan) async {
        await executor.confirm(plan.id);
        return (await plans.get(plan.id, bookId: defaultBookId))!;
      },
      clock: () => clock,
    );
    client.completeHandler = (request) async {
      if (client.requests.length == 1) {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_update","arguments":{"selector":{"from":"2026-12-10","to":"2026-12-10","keyword":"午餐"},"patch":{"amountYuan":"42.00"}}}
''',
        );
      }
      if (client.requests.length == 2) {
        return const AiChatResult(
          text: '{"type":"final","message":"找到两笔午餐，请选择。"}',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"请先选择候选交易。"}',
      );
    };

    final first = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '把午餐改成 42 元',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );
    expect(first.structured.ambiguousCandidates, hasLength(2));
    final candidate = first.structured.ambiguousCandidates.first;
    registry.authorizeCandidate(
      candidate.reference!,
      conversationId: first.conversation.id,
      tool: candidate.candidateTool!,
    );
    var resumedCalls = 0;
    client.completeHandler = (request) async {
      resumedCalls += 1;
      if (resumedCalls == 1) {
        return AiChatResult(
          text: '''
{"type":"tool_request","tool":"prepare_transaction_update","arguments":{"selector":{"candidateReference":"${candidate.reference}"},"patch":{"amountYuan":"42.00"}}}
''',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已修改所选交易。"}',
      );
    };

    final second = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: '使用 ${candidate.reference} 继续刚才的修改请求',
      settings: settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
      conversationId: first.conversation.id,
    );

    expect(second.structured.actionPlanIds, isEmpty);
    final transactions = await ledger.watchSummariesSync(defaultBookId);
    expect(
      transactions
          .where((transaction) => transaction.amountMinor == BigInt.from(4200)),
      hasLength(1),
    );
    expect(
      transactions
          .where((transaction) => transaction.amountMinor == BigInt.from(3800)),
      hasLength(1),
    );
  });
}
