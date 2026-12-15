import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_loop.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_controller.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_parser.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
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

  ChatService buildService({int maxToolRounds = 12}) {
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
      maxToolRounds: maxToolRounds,
      clock: () => clock,
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'events-device',
    );
    chats = ChatRepository(db);
    plans = AiActionPlanStore(db, clock: () => clock);
    client = FakeAiChatClient();
    service = buildService();
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  group('model steps and loop budget', () {
    test('legacy text protocol converts to ToolBatch and FinalAnswer', () {
      final batchStep = parseChatModelStep(
        '{"type":"tool_request","tool":"list_categories","arguments":{}}',
      );
      expect(batchStep, isA<ToolBatch>());
      final calls = (batchStep as ToolBatch).calls;
      expect(calls, hasLength(1));
      expect(calls.single.name, 'list_categories');
      expect(calls.single.arguments, isEmpty);
      expect(calls.single.wireId, isEmpty);

      final finalStep = parseChatModelStep(
        '{"type":"final","message":"已完成。"}',
      );
      expect(finalStep, isA<FinalAnswer>());
      expect((finalStep as FinalAnswer).text, '已完成。');
    });

    test('bounds tool slots, model requests and the single final request', () {
      final events = <RunEvent>[];
      final loop = AgentLoop(
        reasoningLevel: AiReasoningLevel.fast,
        maxToolRounds: 2,
        maxModelRequests: 5,
        runId: 'run-1',
        onEvent: events.add,
      );

      expect(loop.maxModelRequests, 5);
      expect(loop.tryReserveToolCalls(3), isFalse);
      expect(loop.toolRounds, 0);
      expect(loop.tryConsumeToolRound(), isTrue);
      expect(loop.tryConsumeToolRound(), isTrue);
      expect(loop.forceFinal, isTrue);
      expect(loop.remainingToolRounds, 0);
      expect(loop.tryConsumeToolRound(), isFalse);
      expect(loop.tryBeginModelRequest(), isTrue);
      expect(loop.finalRequests, 1);
      expect(loop.tryBeginModelRequest(), isFalse);

      final capped = AgentLoop(
        reasoningLevel: AiReasoningLevel.fast,
        maxToolRounds: 2,
        maxModelRequests: 2,
      );
      expect(capped.tryBeginModelRequest(), isTrue);
      expect(capped.tryBeginModelRequest(), isTrue);
      expect(capped.tryBeginModelRequest(), isFalse);

      final defaults = AgentLoop(reasoningLevel: AiReasoningLevel.fast);
      expect(defaults.maxModelRequests, 8);

      loop.emitEvent(RunEventPhase.started);
      loop.emitEvent(RunEventPhase.toolStarted, tool: 'list_categories');
      loop.emitEvent(RunEventPhase.completed);
      loop.emitEvent(RunEventPhase.failed);
      expect(
        events.map((event) => event.phase).toList(),
        [
          RunEventPhase.started,
          RunEventPhase.toolStarted,
          RunEventPhase.completed,
        ],
      );
      expect(events.map((event) => event.sequence).toList(), [0, 1, 2]);
      expect(events.every((event) => event.runId == 'run-1'), isTrue);
      expect(loop.emitEvent(RunEventPhase.started), isNull);

      final restoredEvents = <RunEvent>[];
      final restored = AgentLoop(
        reasoningLevel: AiReasoningLevel.fast,
        maxToolRounds: 4,
        runId: 'run-resume',
        initialToolRounds: 1,
        initialPermissionRetries: 1,
        initialAutonomousPlans: 1,
        initialModelRequests: 2,
        initialSequence: 5,
        onEvent: restoredEvents.add,
      );
      expect(restored.toolRounds, 1);
      expect(restored.permissionRetries, 1);
      expect(restored.autonomousPlans, 1);
      expect(restored.modelRequests, 2);
      expect(restored.remainingToolRounds, 3);
      expect(restored.remainingModelRequests, 6);
      expect(restored.remainingAutonomousPlans, 2);
      expect(restored.nextSequence, 5);
      restored.emitEvent(RunEventPhase.started);
      expect(restoredEvents.single.sequence, 5);
    });

    test('stop signal notifies once and blocks new budget use', () {
      final signal = RunStopSignal();
      var notifications = 0;
      signal.addListener(() => notifications++);
      final loop = AgentLoop(
        reasoningLevel: AiReasoningLevel.fast,
        stopSignal: signal,
        runId: 'run-stop',
      );

      signal.stop();
      signal.stop();
      expect(signal.isStopped, isTrue);
      expect(notifications, 1);
      expect(loop.isStopped, isTrue);
      expect(loop.tryBeginModelRequest(), isFalse);
      expect(loop.tryConsumeToolRound(), isFalse);
      expect(loop.tryPermissionRetry(), isFalse);
      expect(loop.tryAutonomousPlan(), isFalse);
    });

    test('event guard ignores old runs, duplicate and late terminal events',
        () {
      RunEvent event(String runId, int sequence, String phase) => (
            runId: runId,
            sequence: sequence,
            phase: phase,
            tool: null,
            used: 0,
            limit: 1,
            publicMessage: null,
          );

      final guard = RunEventGuard();
      final started = event('run-a', 0, RunEventPhase.started);
      expect(guard.accept(started), started);
      expect(
        guard.accept(event('run-b', 1, RunEventPhase.toolStarted)),
        isNull,
      );
      expect(
        guard.accept(event('run-a', 0, RunEventPhase.deciding)),
        isNull,
      );
      expect(
        guard.accept(event('run-a', 1, RunEventPhase.completed)),
        isNotNull,
      );
      expect(
        guard.accept(event('run-a', 2, RunEventPhase.answerDelta)),
        isNull,
      );

      guard.reset();
      expect(
        guard.accept(event('run-b', 0, RunEventPhase.started)),
        isNotNull,
      );
    });
  });

  group('chat service progress events', () {
    test('emits incremental events across two tool rounds then answers',
        () async {
      final events = <RunEvent>[];
      final thirdRequested = Completer<void>();
      final releaseThird = Completer<void>();
      client.completeHandler = (request) async {
        if (client.requests.length == 1) {
          return const AiChatResult(
            text: '''
{"type":"tool_request","tool":"list_categories","arguments":{}}
''',
          );
        }
        if (client.requests.length == 2) {
          return const AiChatResult(
            text: '''
{"type":"tool_request","tool":"get_period_summary","arguments":{"from":"2026-12-01","to":"2026-12-11"}}
''',
          );
        }
        if (!thirdRequested.isCompleted) thirdRequested.complete();
        await releaseThird.future;
        return const AiChatResult(
          text: '{"type":"final","message":"已核对分类和本月流水。"}',
          promptTokens: 20,
          completionTokens: 12,
        );
      };

      var futureCompleted = false;
      final future = service
          .sendMessage(
            bookId: defaultBookId,
            text: '查一下分类和本月支出',
            settings: settings,
            onEvent: events.add,
          )
          .whenComplete(() => futureCompleted = true);

      await thirdRequested.future;
      expect(futureCompleted, isFalse);
      expect(
        events.map((event) => event.phase).toList(),
        [
          RunEventPhase.started,
          RunEventPhase.deciding,
          RunEventPhase.toolStarted,
          RunEventPhase.toolFinished,
          RunEventPhase.replanning,
          RunEventPhase.deciding,
          RunEventPhase.toolStarted,
          RunEventPhase.toolFinished,
          RunEventPhase.replanning,
          RunEventPhase.deciding,
        ],
      );
      expect(
        events
            .where((event) => event.phase == RunEventPhase.toolStarted)
            .map((event) => event.tool)
            .toList(),
        ['list_categories', 'get_period_summary'],
      );
      expect(
        events.map((event) => event.sequence).toList(),
        [for (var index = 0; index < events.length; index++) index],
      );
      expect(
        events.any((event) => event.phase == RunEventPhase.answerDelta),
        isFalse,
      );

      releaseThird.complete();
      final result = await future;
      expect(futureCompleted, isTrue);
      expect(result.assistantMessage.content, '已核对分类和本月流水。');
      expect(
        events.map((event) => event.phase).toList().sublist(events.length - 2),
        [RunEventPhase.answerDelta, RunEventPhase.completed],
      );
      expect(events.last.runId, events.first.runId);
      final messages = await chats.messages(result.conversation.id);
      expect(
        messages.where((message) => message.role == ChatMessageRole.tool),
        hasLength(2),
      );
    });

    test('exhausted budget allows one final answer with tools disabled',
        () async {
      final limited = buildService(maxToolRounds: 2);
      final events = <RunEvent>[];
      client.completeHandler = (request) async {
        if (client.requests.length <= 2) {
          return const AiChatResult(
            text: '''
{"type":"tool_request","tool":"list_categories","arguments":{}}
''',
          );
        }
        return const AiChatResult(
          text: '{"type":"final","message":"完成。"}',
        );
      };

      final result = await limited.sendMessage(
        bookId: defaultBookId,
        text: '查两次',
        settings: settings,
        onEvent: events.add,
      );

      expect(client.requests, hasLength(3));
      expect(client.requests[2].systemPrompt, contains('工具额度已用完'));
      expect(result.assistantMessage.content, '完成。');
      expect(
        events.where((event) => event.phase == RunEventPhase.toolStarted),
        hasLength(2),
      );
      expect(events.last.phase, RunEventPhase.completed);
    });

    test(
        'repeated tool request after the final-only request ends with an error',
        () async {
      final limited = buildService(maxToolRounds: 2);
      final events = <RunEvent>[];
      client.completeHandler = (request) async {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"list_categories","arguments":{}}
''',
        );
      };

      await expectLater(
        limited.sendMessage(
          bookId: defaultBookId,
          text: '一直查',
          settings: settings,
          onEvent: events.add,
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.message,
            'message',
            contains('未按要求结束工具调用'),
          ),
        ),
      );

      expect(client.requests, hasLength(3));
      expect(client.requests[2].systemPrompt, contains('工具额度已用完'));
      expect(
        events.where((event) => event.phase == RunEventPhase.toolStarted),
        hasLength(2),
      );
      expect(events.last.phase, RunEventPhase.failed);
      final conversations = await chats.listConversations(defaultBookId);
      final messages = await chats.messages(conversations.single.id);
      expect(
        messages.where((message) => message.role == ChatMessageRole.tool),
        hasLength(2),
      );
    });

    test('empty model reply fails once and terminates', () async {
      final events = <RunEvent>[];
      client.completeHandler = (request) async => const AiChatResult(
            text: '   ',
          );

      await expectLater(
        service.sendMessage(
          bookId: defaultBookId,
          text: '这个月花了多少',
          settings: settings,
          onEvent: events.add,
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.message,
            'message',
            contains('空内容'),
          ),
        ),
      );

      expect(client.requests, hasLength(1));
      expect(
        events.map((event) => event.phase).toList(),
        [
          RunEventPhase.started,
          RunEventPhase.deciding,
          RunEventPhase.failed,
        ],
      );
    });

    test('invalid protocol ends without dispatching a tool or retrying',
        () async {
      final events = <RunEvent>[];
      client.completeHandler = (request) async => const AiChatResult(
            text: '''
{"type":"tool_request","tool":"list_categories","arguments":"not-json"}
''',
          );

      await expectLater(
        service.sendMessage(
          bookId: defaultBookId,
          text: '查一下分类',
          settings: settings,
          onEvent: events.add,
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.message,
            'message',
            contains('格式不正确'),
          ),
        ),
      );

      expect(client.requests, hasLength(1));
      expect(
        events.where((event) => event.phase == RunEventPhase.toolStarted),
        isEmpty,
      );
      expect(events.last.phase, RunEventPhase.failed);
    });

    test('plan progress reports preflight and awaiting confirmation', () async {
      final events = <RunEvent>[];
      client.completeHandler = (request) async {
        if (client.requests.length == 1) {
          return const AiChatResult(
            text: '''
{"type":"tool_request","tool":"prepare_budget_create","arguments":{"name":"餐饮预算","amountYuan":"500.00","allExpenses":true}}
''',
          );
        }
        return const AiChatResult(
          text: '{"type":"final","message":"已生成预算计划。"}',
        );
      };

      final result = await service.sendMessage(
        bookId: defaultBookId,
        text: '建立一个 500 元餐饮预算',
        settings: settings,
        onEvent: events.add,
      );

      expect(result.structured.actionPlanId, isNotNull);
      expect(
        events.map((event) => event.phase).toList(),
        [
          RunEventPhase.started,
          RunEventPhase.deciding,
          RunEventPhase.toolStarted,
          RunEventPhase.toolFinished,
          RunEventPhase.preflight,
          RunEventPhase.awaitingConfirmation,
          RunEventPhase.replanning,
          RunEventPhase.deciding,
          RunEventPhase.answerDelta,
          RunEventPhase.completed,
        ],
      );
      expect(
        events
            .firstWhere((event) => event.phase == RunEventPhase.preflight)
            .tool,
        'prepare_budget_create',
      );
      expect(
        events
            .firstWhere(
              (event) => event.phase == RunEventPhase.awaitingConfirmation,
            )
            .tool,
        'prepare_budget_create',
      );
    });

    test('stop signal cancels a pending model decision and ignores late data',
        () async {
      final events = <RunEvent>[];
      final signal = RunStopSignal();
      final response = Completer<AiChatResult>();
      final requestSeen = Completer<void>();
      client.completeHandler = (request) {
        if (!requestSeen.isCompleted) requestSeen.complete();
        return response.future;
      };

      var finished = false;
      final future = service
          .sendMessage(
            bookId: defaultBookId,
            text: '这个月花了多少',
            settings: settings,
            onEvent: events.add,
            stopSignal: signal,
          )
          .whenComplete(() => finished = true);

      await requestSeen.future;
      expect(
        events.map((event) => event.phase).toList(),
        [RunEventPhase.started, RunEventPhase.deciding],
      );
      signal.stop();
      await expectLater(future, throwsA(isA<ChatRunStoppedException>()));
      expect(finished, isTrue);
      expect(client.requests, hasLength(1));
      expect(
        events.map((event) => event.phase).toList(),
        [
          RunEventPhase.started,
          RunEventPhase.deciding,
          RunEventPhase.stopping,
          RunEventPhase.paused,
        ],
      );

      response.complete(
        const AiChatResult(
          text: '''
{"type":"tool_request","tool":"list_categories","arguments":{}}
''',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(client.requests, hasLength(1));
      expect(events.last.phase, RunEventPhase.paused);
      final conversations = await chats.listConversations(defaultBookId);
      final messages = await chats.messages(conversations.single.id);
      expect(
        messages.where((message) => message.role == ChatMessageRole.tool),
        isEmpty,
      );
      expect(
        messages.where((message) => message.role == ChatMessageRole.assistant),
        isEmpty,
      );
    });
  });

  group('chat controller progress and stop', () {
    test('subscribes to events and handles stop without an error', () async {
      final controller = ChatController(
        chatRepository: chats,
        chatService: service,
        bookId: defaultBookId,
        clock: () => clock,
      );
      await controller.initialize();
      final requestSeen = Completer<void>();
      final response = Completer<AiChatResult>();
      client.completeHandler = (request) {
        if (!requestSeen.isCompleted) requestSeen.complete();
        return response.future;
      };

      final sendFuture = controller.send(
        text: '这个月花了多少',
        settings: settings,
      );
      await requestSeen.future;
      expect(controller.sending, isTrue);
      expect(controller.lastRunEvent?.phase, RunEventPhase.deciding);

      controller.stop();
      await sendFuture;
      expect(controller.sending, isFalse);
      expect(controller.stopping, isFalse);
      expect(controller.error, isNull);
      expect(
        controller.runEvents.map((event) => event.phase).toList(),
        [
          RunEventPhase.started,
          RunEventPhase.deciding,
          RunEventPhase.stopping,
          RunEventPhase.paused,
        ],
      );
      expect(controller.lastRunEvent?.phase, RunEventPhase.paused);

      response.complete(
        const AiChatResult(
          text: '{"type":"final","message":"迟到的回答"}',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.lastRunEvent?.phase, RunEventPhase.paused);
      expect(controller.runEvents, hasLength(4));
      controller.dispose();
    });
  });
}
