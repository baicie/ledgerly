import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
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

  test('does not execute more than two tool rounds', () async {
    client.completeHandler = (request) async {
      if (client.requests.length < 3) {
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

    expect(client.requests, hasLength(3));
    expect(client.requests[2].systemPrompt, contains('工具额度已用完'));
    expect(result.structured.toolNames, ['get_period_summary']);
    final messages = await chats.messages(result.conversation.id);
    expect(
      messages.where((message) => message.role == ChatMessageRole.tool),
      hasLength(2),
    );
  });
}
