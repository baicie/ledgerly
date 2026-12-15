import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_loop.dart';
import 'package:ledgerly_client/ai/agent/agent_run.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_controller.dart';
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
  late AiAgentRunStore runs;
  late FakeAiChatClient client;
  late ChatService service;
  late AiActionExecutor executor;

  const settings = AiSettings(
    apiKey: 'sk-test',
    baseUrl: 'https://api.deepseek.com',
    model: 'deepseek-v4-flash',
    autoGenerate: true,
  );
  final clock = DateTime(2026, 12, 11, 10);
  const createPayload = '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''';
  const originalQuestion = '帮我记一笔午餐 38 元，银行卡支付';

  ChatService buildService({
    AiAutoPlanExecutor? autoExecutePlan,
    int maxToolRounds = 12,
  }) {
    return ChatService(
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
      runStore: runs,
      autoExecutePlan: autoExecutePlan,
      maxToolRounds: maxToolRounds,
      clock: () => clock,
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'chat-device');
    app = LedgerAppService(ledger);
    chats = ChatRepository(db);
    plans = AiActionPlanStore(db, clock: () => clock);
    runs = AiAgentRunStore(db, clock: () => clock);
    client = FakeAiChatClient();
    executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    service = buildService();
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<
      ({
        ChatConversation conversation,
        AiAgentRun run,
        AiActionPlan plan,
      })> prepareAndStop({AiSettings runSettings = settings}) async {
    final stop = RunStopSignal();
    client.completeHandler = (_) async {
      return const AiChatResult(text: createPayload);
    };
    await expectLater(
      service.sendMessage(
        bookId: defaultBookId,
        text: originalQuestion,
        settings: runSettings,
        stopSignal: stop,
        onEvent: (event) {
          if (event.phase == RunEventPhase.toolFinished) stop.stop();
        },
      ),
      throwsA(isA<ChatRunStoppedException>()),
    );
    final conversation = (await chats.listConversations(defaultBookId)).single;
    final run = (await runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    final plan = (await plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    expect(run.status, AiAgentRunStatus.stopped);
    expect(plan.status, AiActionPlanStatus.awaitingConfirmation);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    return (conversation: conversation, run: run, plan: plan);
  }

  test(
      'stopped plan confirms once, wakes the original query and ignores a '
      'double click', () async {
    final prepared = await prepareAndStop();
    await executor.confirm(prepared.plan.id);
    final applied = (await plans.get(
      prepared.plan.id,
      bookId: defaultBookId,
    ))!;
    expect(applied.status, AiActionPlanStatus.applied);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(await ledger.listPending(defaultBookId), hasLength(1));

    var resumedCalls = 0;
    client.completeHandler = (_) async {
      resumedCalls += 1;
      return const AiChatResult(
        text: '{"type":"final","message":"午餐已记录，后续查询也已继续。"}',
      );
    };
    final controller = ChatController(
      chatRepository: chats,
      chatService: service,
      runStore: runs,
      bookId: defaultBookId,
      clock: () => clock,
    );
    await controller.initialize(
      preferredConversationId: prepared.conversation.id,
    );
    expect(controller.canResume, isTrue);

    final results = await Future.wait([
      controller.continueAfterConfirmation(
        planId: prepared.plan.id,
        settings: settings,
      ),
      controller.continueAfterConfirmation(
        planId: prepared.plan.id,
        settings: settings,
      ),
    ]);

    expect(results.whereType<ChatTurnResult>(), hasLength(1));
    expect(resumedCalls, 1);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(await ledger.listPending(defaultBookId), hasLength(1));
    expect(
      client.requests.last.userPrompt,
      contains(originalQuestion),
    );
    final completed = (await runs.loadRun(prepared.run.id))!;
    expect(completed.status, AiAgentRunStatus.completed);
    expect(
      completed.remainingRequests,
      lessThanOrEqualTo(prepared.run.remainingRequests),
    );
    expect(
      (await runs.stepsForRun(prepared.run.id))
          .where((step) => step.stepKey == 'auto-${prepared.plan.id}'),
      hasLength(1),
    );
    expect(await plans.get(prepared.plan.id, bookId: defaultBookId), isNotNull);
    expect((await plans.get(prepared.plan.id, bookId: defaultBookId))!.status,
        AiActionPlanStatus.applied);
  });

  test('starting a new conversation clears stale waiting state', () async {
    client.completeHandler = (_) async {
      return const AiChatResult(text: createPayload);
    };
    final controller = ChatController(
      chatRepository: chats,
      chatService: service,
      runStore: runs,
      bookId: defaultBookId,
      clock: () => clock,
    );
    await controller.initialize();
    await controller.send(text: originalQuestion, settings: settings);
    expect(controller.waitingForConfirmation, isTrue);
    expect(controller.canContinueTask, isFalse);
    expect(controller.lastRunEvent?.phase, RunEventPhase.awaitingConfirmation);

    controller.startNewConversation();
    expect(controller.lastRunEvent, isNull);
    expect(controller.runEvents, isEmpty);
    expect(controller.streamingAnswer, isEmpty);
    expect(controller.waitingForConfirmation, isFalse);
    expect(controller.canContinueTask, isFalse);
    expect(controller.resumableRun, isNull);
    controller.dispose();
  });

  test('an applied plan no longer blocks restart continuation', () async {
    final prepared = await prepareAndStop();
    final pendingController = ChatController(
      chatRepository: chats,
      chatService: service,
      runStore: runs,
      bookId: defaultBookId,
      clock: () => clock,
    );
    await pendingController.initialize(
      preferredConversationId: prepared.conversation.id,
    );
    expect(pendingController.waitingForConfirmation, isTrue);
    expect(pendingController.canContinueTask, isFalse);
    pendingController.dispose();

    await executor.confirm(prepared.plan.id);
    final restarted = ChatController(
      chatRepository: chats,
      chatService: service,
      runStore: runs,
      bookId: defaultBookId,
      clock: () => clock,
    );
    await restarted.initialize(
      preferredConversationId: prepared.conversation.id,
    );
    expect(restarted.waitingForConfirmation, isFalse);
    expect(restarted.canContinueTask, isTrue);

    client.completeHandler = (_) async {
      return const AiChatResult(
        text: '{"type":"final","message":"重启后只补查，没有重复写入。"}',
      );
    };
    expect(
      await restarted.resume(settings: settings),
      isNotNull,
    );
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(await ledger.listPending(defaultBookId), hasLength(1));
    expect(
      (await runs.loadRun(prepared.run.id))!.status,
      AiAgentRunStatus.completed,
    );
    restarted.dispose();
  });

  test('controller ignores a plan that is not bound to the active run',
      () async {
    final prepared = await prepareAndStop();
    final controller = ChatController(
      chatRepository: chats,
      chatService: service,
      runStore: runs,
      bookId: defaultBookId,
      clock: () => clock,
    );
    await controller.initialize(
      preferredConversationId: prepared.conversation.id,
    );
    final requestsBefore = client.requests.length;

    expect(
      await controller.continueAfterConfirmation(
        planId: 'old-or-unbound-plan',
        settings: settings,
      ),
      isNull,
    );
    expect(client.requests, hasLength(requestsBefore));
    expect(
      (await plans.get(prepared.plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.awaitingConfirmation,
    );
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    controller.dispose();
  });

  test(
      'restart reconciles an applied plan from the plan table without '
      'dispatching the write again', () async {
    final prepared = await prepareAndStop();
    await executor.confirm(prepared.plan.id);
    final restarted = buildService();
    client.completeHandler = (_) async {
      return const AiChatResult(
        text: '{"type":"final","message":"已恢复并完成剩余查询。"}',
      );
    };

    final result = await restarted.resumeRun(
      bookId: defaultBookId,
      runId: prepared.run.id,
      settings: settings,
    );
    expect(result, isNotNull);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(await ledger.listPending(defaultBookId), hasLength(1));
    expect(
      (await runs.stepsForRun(prepared.run.id))
          .where((step) => step.stepKey == 'auto-${prepared.plan.id}'),
      hasLength(1),
    );
    expect(
      (await runs.loadRun(prepared.run.id))!.status,
      AiAgentRunStatus.completed,
    );
    await expectLater(
      restarted.resumeRun(
        bookId: defaultBookId,
        runId: prepared.run.id,
        settings: settings,
      ),
      throwsA(isA<ChatException>()),
    );
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
  });

  test(
      'an expired pending plan resumes only as an explanation and never '
      'confirms itself', () async {
    final prepared = await prepareAndStop();
    await plans.markExpired(prepared.plan.id, bookId: defaultBookId);
    final requestsBefore = client.requests.length;
    final restarted = buildService();

    final result = await restarted.resumeRun(
      bookId: defaultBookId,
      runId: prepared.run.id,
      settings: settings,
    );

    expect(result, isNotNull);
    expect(result!.assistantMessage.content, contains('过期'));
    expect(client.requests, hasLength(requestsBefore));
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    expect(
      (await plans.get(prepared.plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.expired,
    );
  });

  test(
      'two identical new user messages create two independently scoped '
      'writes', () async {
    final autonomous = buildService(
      autoExecutePlan: (plan) async {
        await executor.confirm(plan.id);
        return (await plans.get(plan.id, bookId: defaultBookId))!;
      },
    );
    var modelCalls = 0;
    client.completeHandler = (_) async {
      modelCalls += 1;
      if (modelCalls.isOdd) return const AiChatResult(text: createPayload);
      return const AiChatResult(
        text: '{"type":"final","message":"午餐已记录。"}',
      );
    };
    final autonomousSettings = settings.copyWith(
      chatExecutionMode: AiChatExecutionMode.autonomous,
    );

    final first = await autonomous.sendMessage(
      bookId: defaultBookId,
      text: originalQuestion,
      settings: autonomousSettings,
    );
    await autonomous.sendMessage(
      bookId: defaultBookId,
      text: originalQuestion,
      settings: autonomousSettings,
      conversationId: first.conversation.id,
    );

    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(2));
    final conversation = first.conversation;
    expect(
      await plans.listForConversation(
        conversation.id,
        bookId: defaultBookId,
      ),
      hasLength(2),
    );
  });

  test(
      'a non-stop pending plan leaves the run awaiting confirmation and '
      'continues only after the card is applied', () async {
    client.completeHandler = (_) async {
      return const AiChatResult(text: createPayload);
    };
    final pending = await service.sendMessage(
      bookId: defaultBookId,
      text: originalQuestion,
      settings: settings,
    );
    final conversation = pending.conversation;
    final run = (await runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    final plan = (await plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    expect(run.status, AiAgentRunStatus.awaitingConfirmation);
    expect(pending.assistantMessage.content, contains('确认'));
    expect(client.requests, hasLength(1));
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);

    await executor.confirm(plan.id);
    client.completeHandler = (_) async {
      return const AiChatResult(
        text: '{"type":"final","message":"确认后已完成剩余查询。"}',
      );
    };
    final result = await service.continueAfterConfirmation(
      bookId: defaultBookId,
      planId: plan.id,
      settings: settings,
    );
    expect(result, isNotNull);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
    expect(await ledger.listPending(defaultBookId), hasLength(1));
    expect(
      (await runs.loadRun(run.id))!.status,
      AiAgentRunStatus.completed,
    );
  });

  test(
      'a cancelled plan continues with read-only facts and cannot prepare '
      'another write', () async {
    final prepared = await prepareAndStop();
    await executor.cancel(prepared.plan.id);
    final restarted = buildService();
    var calls = 0;
    client.completeHandler = (_) async {
      calls += 1;
      if (calls == 1) {
        return const AiChatResult(
          text:
              '{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"37.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}',
        );
      }
      if (calls == 2) {
        return const AiChatResult(
          text:
              '{"type":"tool_request","tool":"get_account_balance","arguments":{}}',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"取消已记录，当前余额已查询。"}',
      );
    };

    final result = await restarted.continueAfterConfirmation(
      bookId: defaultBookId,
      planId: prepared.plan.id,
      settings: settings,
    );
    expect(result, isNotNull);
    expect(calls, 3);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    expect(
      await plans.listForConversation(
        prepared.conversation.id,
        bookId: defaultBookId,
      ),
      hasLength(1),
    );
    expect(
      (await plans.get(prepared.plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.cancelled,
    );
  });

  test(
      'recovery keeps the original reasoning, timeout, memory scope and '
      'event sequence', () async {
    final strict = settings.copyWith(
      reasoningLevel: AiReasoningLevel.strict,
      memoryMode: AiMemoryMode.book,
    );
    final prepared = await prepareAndStop(runSettings: strict);
    expect(prepared.run.taskSummary['event_sequence'], isNotNull);
    await executor.confirm(prepared.plan.id);
    final restarted = buildService();
    client.completeHandler = (_) async {
      return const AiChatResult(
        text: '{"type":"final","message":"原权限范围查询已完成。"}',
      );
    };

    await restarted.resumeRun(
      bookId: defaultBookId,
      runId: prepared.run.id,
      settings: settings.copyWith(
        reasoningLevel: AiReasoningLevel.fast,
        memoryMode: AiMemoryMode.allBooks,
      ),
    );
    final request = client.requests.last;
    expect(request.settings.reasoningLevel, AiReasoningLevel.strict);
    expect(request.settings.memoryMode, AiMemoryMode.book);
    expect(request.timeout, const Duration(seconds: 45));
  });

  test('a connection failure pauses the run for a later resume', () async {
    final prepared = await prepareAndStop();
    await executor.confirm(prepared.plan.id);
    final restarted = buildService();
    var calls = 0;
    client.completeHandler = (_) async {
      calls += 1;
      if (calls == 1) {
        throw const AiChatException(
          '连接中断',
          code: 'connectionError',
        );
      }
      return const AiChatResult(
        text: '{"type":"final","message":"网络恢复后已完成。"}',
      );
    };

    await expectLater(
      restarted.resumeRun(
        bookId: defaultBookId,
        runId: prepared.run.id,
        settings: settings,
      ),
      throwsA(isA<ChatException>()),
    );
    expect(
      (await runs.loadRun(prepared.run.id))!.status,
      AiAgentRunStatus.paused,
    );
    final resumed = await restarted.resumeRun(
      bookId: defaultBookId,
      runId: prepared.run.id,
      settings: settings,
    );
    expect(resumed, isNotNull);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));
  });

  test('resumed run does not repeat an already started final request',
      () async {
    final stop = RunStopSignal();
    client.completeHandler = (_) async {
      stop.stop();
      return const AiChatResult(
        text: '{"type":"final","message":"完成"}',
      );
    };
    final constrained = buildService(maxToolRounds: 0);
    await expectLater(
      constrained.sendMessage(
        bookId: defaultBookId,
        text: '查一下',
        settings: settings,
        stopSignal: stop,
      ),
      throwsA(isA<ChatRunStoppedException>()),
    );
    final conversation = (await chats.listConversations(defaultBookId)).single;
    final run = (await runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    expect(client.requests, hasLength(1));
    final restarted = buildService(maxToolRounds: 0);
    await expectLater(
      restarted.resumeRun(
        bookId: defaultBookId,
        runId: run.id,
        settings: settings,
      ),
      throwsA(isA<ChatException>()),
    );
    expect(client.requests, hasLength(1));
  });

  test(
      'usage aggregates across confirmation continuation and missing tokens stay unknown',
      () async {
    Future<ChatMessage> runCase({
      required int? promptTokens,
      required int? completionTokens,
      required int? expectedPrompt,
      required int? expectedCompletion,
      required int expectedBytes,
      required bool expectedKnown,
    }) async {
      client.completeHandler = (_) async {
        return AiChatResult(
          text: createPayload,
          promptTokens: promptTokens,
          completionTokens: completionTokens,
          requestBytes: 500,
        );
      };
      final pending = await service.sendMessage(
        bookId: defaultBookId,
        text: originalQuestion,
        settings: settings,
      );
      final plan = (await plans.listForConversation(
        pending.conversation.id,
        bookId: defaultBookId,
      ))
          .single;
      await executor.confirm(plan.id);
      client.completeHandler = (_) async {
        return const AiChatResult(
          text: '{"type":"final","message":"已记录。"}',
          promptTokens: 7,
          completionTokens: 2,
          requestBytes: 350,
        );
      };
      final restarted = buildService();
      final result = await restarted.continueAfterConfirmation(
        bookId: defaultBookId,
        planId: plan.id,
        settings: settings,
      );
      expect(result, isNotNull);
      final message = result!.assistantMessage;
      expect(message.promptTokens, expectedPrompt);
      expect(message.completionTokens, expectedCompletion);
      final usage =
          (jsonDecode(message.structuredJson!) as Map)['usage'] as Map;
      expect(usage['prompt_tokens'], expectedPrompt);
      expect(usage['completion_tokens'], expectedCompletion);
      expect(usage['request_bytes'], expectedBytes);
      expect(usage['known'], expectedKnown);
      return message;
    }

    final known = await runCase(
      promptTokens: 31,
      completionTokens: 17,
      expectedPrompt: 38,
      expectedCompletion: 19,
      expectedBytes: 850,
      expectedKnown: true,
    );
    final usage = (jsonDecode(known.structuredJson!) as Map)['usage'] as Map;
    expect(usage.keys.toSet(), {
      'prompt_tokens',
      'completion_tokens',
      'request_bytes',
      'known',
    });

    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'chat-device');
    app = LedgerAppService(ledger);
    chats = ChatRepository(db);
    plans = AiActionPlanStore(db, clock: () => clock);
    runs = AiAgentRunStore(db, clock: () => clock);
    client = FakeAiChatClient();
    executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      clock: () => clock,
    );
    service = buildService();
    await ledger.seedIfEmpty();
    await runCase(
      promptTokens: null,
      completionTokens: null,
      expectedPrompt: null,
      expectedCompletion: null,
      expectedBytes: 850,
      expectedKnown: false,
    );
  });
}
