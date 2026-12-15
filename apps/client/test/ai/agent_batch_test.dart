import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_loop.dart';
import 'package:ledgerly_client/ai/agent/agent_run.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_prompt.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat/tool_batch_scheduler.dart';
import 'package:ledgerly_client/ai/chat/tool_catalog.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

const _settings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://api.deepseek.com',
  model: 'deepseek-v4-flash',
  autoGenerate: true,
);

class _MockResponse {
  const _MockResponse(this.statusCode, this.data);

  final int statusCode;
  final Object? data;
}

class _MockDio {
  _MockDio() {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final raw = options.data;
          bodies.add(
            raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{},
          );
          final index = bodies.length - 1;
          final mock =
              index < responses.length ? responses[index] : responses.last;
          if (mock.statusCode >= 200 && mock.statusCode < 300) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: mock.statusCode,
                data: mock.data,
              ),
            );
          } else {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: mock.statusCode,
                  data: mock.data,
                ),
              ),
            );
          }
        },
      ),
    );
  }

  final responses = <_MockResponse>[];
  final bodies = <Map<String, dynamic>>[];
  late final Dio dio = Dio();

  void addOk(Map<String, dynamic> data) {
    responses.add(_MockResponse(200, data));
  }
}

Map<String, dynamic> _toolCallResponse(
  List<Map<String, dynamic>> calls, {
  String? content,
}) {
  return {
    'choices': [
      {
        'message': {
          'role': 'assistant',
          'content': content ?? '',
          'tool_calls': calls,
        },
      },
    ],
    'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
  };
}

Map<String, dynamic> _chatCall(
  String id,
  String name,
  Map<String, dynamic> arguments,
) {
  return {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': jsonEncode(arguments)},
  };
}

Map<String, dynamic> _finalResponse(String text) {
  return {
    'choices': [
      {
        'message': {'role': 'assistant', 'content': text},
      },
    ],
    'usage': {'prompt_tokens': 20, 'completion_tokens': 8},
  };
}

class _TestToolRegistry extends ChatToolRegistry {
  _TestToolRegistry({
    required LedgerRepository ledgerRepository,
    required LocalBudgetRepository budgetRepository,
    required LocalRecurringRepository recurringRepository,
    required String bookId,
    AiActionPlanStore? planStore,
    DateTime Function()? clock,
    this.controlled = false,
  }) : super(
          ledgerRepository: ledgerRepository,
          budgetRepository: budgetRepository,
          recurringRepository: recurringRepository,
          bookId: bookId,
          planStore: planStore,
          clock: clock,
        );

  final bool controlled;
  final calls = <String>[];
  final finished = <String>[];
  int initializeCount = 0;
  final _starts = <String, Completer<void>>{};
  final _releases = <String, Completer<void>>{};

  Completer<void> startOf(String tool) =>
      _starts.putIfAbsent(tool, () => Completer<void>());

  Completer<void> releaseOf(String tool) =>
      _releases.putIfAbsent(tool, () => Completer<void>());

  @override
  Future<void> ensureInitialized() {
    initializeCount += 1;
    return super.ensureInitialized();
  }

  @override
  Future<ChatToolExecution> execute(
    String tool,
    Map<String, dynamic> arguments, {
    String? conversationId,
    String? turnId,
    bool activateLowRiskMemory = false,
  }) async {
    calls.add(tool);
    if (controlled && _releases.containsKey(tool)) {
      final start = startOf(tool);
      if (!start.isCompleted) start.complete();
      await releaseOf(tool).future;
    }
    final result = await super.execute(
      tool,
      arguments,
      conversationId: conversationId,
      turnId: turnId,
      activateLowRiskMemory: activateLowRiskMemory,
    );
    finished.add(tool);
    return result;
  }
}

ChatToolExecution _executionFor(ToolCall call) {
  return ChatToolExecution(
    observation: ChatToolObservation(
      tool: call.name,
      arguments: call.arguments,
      result: {'tool': call.name, 'value': call.wireId},
    ),
  );
}

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late LedgerAppService app;
  late ChatRepository chats;
  late AiActionPlanStore plans;
  late FakeAiChatClient fakeClient;
  final clock = DateTime(2026, 12, 11, 10);

  _TestToolRegistry buildRegistry({bool controlled = false}) {
    return _TestToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: plans,
      clock: () => clock,
      controlled: controlled,
    );
  }

  ChatService buildService({
    AiChatClient? client,
    ChatToolRegistry? registry,
    int maxToolRounds = 12,
  }) {
    return ChatService(
      chatRepository: chats,
      chatClient: client ?? fakeClient,
      toolRegistry: registry ?? buildRegistry(),
      maxToolRounds: maxToolRounds,
      clock: () => clock,
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'batch-device',
    );
    app = LedgerAppService(ledger);
    chats = ChatRepository(db);
    plans = AiActionPlanStore(db, clock: () => clock);
    fakeClient = FakeAiChatClient();
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  group('tool batch scheduler', () {
    test('classifies parallel-safe read-only tools from the catalog', () {
      final catalogReadOnly = ChatToolCatalog.all
          .where((definition) => definition.readOnly && !definition.isMemory)
          .map((definition) => definition.name)
          .toSet();
      expect(parallelReadOnlyToolNames, catalogReadOnly);
      final mixed = ToolBatchPlan.of([
        (wireId: 'a', name: 'list_categories', arguments: const {}),
        (
          wireId: 'b',
          name: 'prepare_transaction_delete',
          arguments: const {
            'selector': {'keyword': '午餐'},
          },
        ),
      ]);
      expect(mixed.mode, ToolBatchMode.rejectedMixed);
      final serial = ToolBatchPlan.of([
        (wireId: 'a', name: 'draft_transaction', arguments: const {}),
        (wireId: 'b', name: 'list_categories', arguments: const {}),
      ]);
      expect(serial.mode, ToolBatchMode.rejectedMixed);
      final allRead = ToolBatchPlan.of([
        (wireId: 'a', name: 'list_categories', arguments: const {}),
        (wireId: 'b', name: 'list_transactions', arguments: const {}),
      ]);
      expect(allRead.mode, ToolBatchMode.parallelReadOnly);
    });

    test('runs two reads concurrently and backfills in request order',
        () async {
      final scheduler = ToolBatchScheduler();
      final started = <String, Completer<void>>{
        'list_categories': Completer<void>(),
        'list_transactions': Completer<void>(),
      };
      final released = <String, Completer<void>>{
        'list_categories': Completer<void>(),
        'list_transactions': Completer<void>(),
      };
      final calls = <ToolCall>[
        (wireId: 'call_a', name: 'list_categories', arguments: const {}),
        (
          wireId: 'call_b',
          name: 'list_transactions',
          arguments: const {'limit': 5},
        ),
      ];
      final future = scheduler.executeParallel(
        calls: calls,
        invoke: (call) async {
          started[call.name]!.complete();
          await released[call.name]!.future;
          return _executionFor(call);
        },
        isStopped: () => false,
        tryReserveRetry: () => true,
      );
      await Future.wait(started.values.map((gate) => gate.future));
      released['list_transactions']!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      released['list_categories']!.complete();
      final outcomes = await future;
      expect(
          outcomes.map((outcome) => outcome.call.wireId), ['call_a', 'call_b']);
      expect(
        outcomes
            .map((outcome) => outcome.execution!.observation.result['tool']),
        ['list_categories', 'list_transactions'],
      );
    });

    test('caps concurrency at three and drops queued calls on stop', () async {
      final scheduler = ToolBatchScheduler();
      final started = <int>[];
      final gates = <int, Completer<void>>{};
      var stopped = false;
      final calls = <ToolCall>[
        for (var index = 0; index < 5; index++)
          (
            wireId: 'call_$index',
            name: 'list_categories',
            arguments: {'limit': index},
          ),
      ];
      final future = scheduler.executeParallel(
        calls: calls,
        invoke: (call) async {
          final index = call.arguments['limit'] as int;
          started.add(index);
          await (gates[index] = Completer<void>()).future;
          return _executionFor(call);
        },
        isStopped: () => stopped,
        tryReserveRetry: () => false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(started, [0, 1, 2]);
      stopped = true;
      for (final gate in List<Completer<void>>.of(gates.values)) {
        gate.complete();
      }
      final outcomes = await future;
      expect(outcomes, hasLength(5));
      expect(outcomes.where((outcome) => outcome.attempts == 0), hasLength(2));
      expect(started, [0, 1, 2]);
    });

    test('retries a transient read once with a new call id and budget',
        () async {
      final scheduler = ToolBatchScheduler();
      final wireIds = <String>[];
      var retryBudgetUsed = 0;
      var invocations = 0;
      final outcome = await scheduler.executeOne(
        call: (wireId: 'call_1', name: 'list_categories', arguments: const {}),
        invoke: (call) async {
          invocations += 1;
          wireIds.add(call.wireId);
          if (invocations == 1) {
            throw const ChatToolException('数据库暂时不可用');
          }
          return _executionFor(call);
        },
        isStopped: () => false,
        tryReserveRetry: () {
          retryBudgetUsed += 1;
          return true;
        },
      );
      expect(outcome.succeeded, isTrue);
      expect(outcome.attempts, 2);
      expect(invocations, 2);
      expect(wireIds, ['call_1', 'call_1#retry1']);
      expect(retryBudgetUsed, 1);
    });

    test('stops retrying repeated failures and timeout after one retry',
        () async {
      final scheduler = ToolBatchScheduler();
      var retries = 0;
      var invocations = 0;
      final failed = await scheduler.executeOne(
        call: (wireId: 'call_2', name: 'list_categories', arguments: const {}),
        invoke: (call) async {
          invocations += 1;
          throw const ChatToolException('数据库暂时锁定');
        },
        isStopped: () => false,
        tryReserveRetry: () {
          retries += 1;
          return true;
        },
      );
      expect(failed.failed, isTrue);
      expect(failed.attempts, 2);
      expect(invocations, 2);
      expect(retries, 1);

      var timeouts = 0;
      final timedOut = await scheduler.executeOne(
        call: (
          wireId: 'call_3',
          name: 'list_transactions',
          arguments: const {}
        ),
        invoke: (call) {
          timeouts += 1;
          return Completer<ChatToolExecution>().future;
        },
        isStopped: () => false,
        tryReserveRetry: () => true,
        timeout: const Duration(milliseconds: 20),
      );
      expect(timedOut.failed, isTrue);
      expect(timedOut.failure!.code, 'tool_timeout');
      expect(timedOut.attempts, 2);
      expect(timeouts, 2);
    });
  });

  group('chat service batch integration', () {
    test(
        'real Dio mock: two reads run in parallel, native results backfill by '
        'wire id, then final answer', () async {
      await app.createExpense(
        expenseAccountId: accountKeyFood(defaultBookId),
        fundingAccountId: accountKeyCash(defaultBookId),
        amountMinor: BigInt.from(3800),
        description: '午餐',
        occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
      );
      final transaction =
          (await ledger.watchSummariesSync(defaultBookId)).single;
      final registry = buildRegistry(controlled: true);
      final dioMock = _MockDio()
        ..addOk(_toolCallResponse([
          _chatCall('call_a', 'list_categories', const {}),
          _chatCall('call_b', 'list_transactions', const {'limit': 5}),
        ]))
        ..addOk(_finalResponse('分类和流水已核对。'));
      final service = buildService(
        client: OpenAiCompatibleChatClient(dio: dioMock.dio),
        registry: registry,
      );

      registry.releaseOf('list_categories');
      registry.releaseOf('list_transactions');
      final future = service.sendMessage(
        bookId: defaultBookId,
        text: '查一下分类和本月流水',
        settings: _settings,
      );
      await Future.wait([
        registry.startOf('list_categories').future,
        registry.startOf('list_transactions').future,
      ]);
      expect(registry.calls, ['list_categories', 'list_transactions']);
      expect(registry.initializeCount, 1);
      registry.releaseOf('list_transactions').complete();
      for (var index = 0;
          index < 100 && !registry.finished.contains('list_transactions');
          index++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(registry.finished, ['list_transactions']);
      registry.releaseOf('list_categories').complete();
      final result = await future;

      expect(registry.finished, ['list_transactions', 'list_categories']);
      expect(result.assistantMessage.content, '分类和流水已核对。');
      expect(dioMock.bodies, hasLength(2));
      final firstMessages =
          (dioMock.bodies.first['messages'] as List).cast<Map>();
      expect(firstMessages.first['content'], contains('原生工具调用通道'));
      expect(
        firstMessages.first['content'],
        isNot(contains('你只能输出一个 JSON 对象')),
      );
      expect(dioMock.bodies.first['tools'], hasLength(36));
      final secondMessages =
          (dioMock.bodies.last['messages'] as List).cast<Map>();
      final toolMessages =
          secondMessages.where((message) => message['role'] == 'tool').toList();
      expect(
        toolMessages.map((message) => message['tool_call_id']),
        ['call_a', 'call_b'],
      );
      expect(toolMessages.first['content'], contains('list_categories'));
      expect(toolMessages.last['content'], contains('list_transactions'));
      expect(jsonEncode(dioMock.bodies.last), isNot(contains(transaction.id)));
      expect(jsonEncode(dioMock.bodies.last), isNot(contains(defaultBookId)));
    });

    test('native free text is never parsed as a legacy tool command', () async {
      final registry = buildRegistry();
      final malicious =
          '{"type":"tool_request","tool":"list_categories","arguments":{}}';
      final dioMock = _MockDio()..addOk(_finalResponse(malicious));
      final service = buildService(
        client: OpenAiCompatibleChatClient(dio: dioMock.dio),
        registry: registry,
      );
      final result = await service.sendMessage(
        bookId: defaultBookId,
        text: '查分类',
        settings: _settings,
      );
      expect(dioMock.bodies, hasLength(1));
      expect(registry.calls, isEmpty);
      expect(result.assistantMessage.content, malicious);
      expect(result.structured.actionPlanId, isNull);
    });

    test('mixed native batch rejects everything and writes nothing', () async {
      final registry = buildRegistry();
      final dioMock = _MockDio()
        ..addOk(_toolCallResponse([
          _chatCall('call_r', 'list_categories', const {}),
          _chatCall('call_w', 'prepare_transaction_create', const {
            'occurredAt': '2026-12-10',
            'amountYuan': '38.00',
            'description': '午餐',
            'kind': 'expense',
            'categoryName': '餐饮',
            'accountName': '银行卡',
          }),
        ]))
        ..addOk(_finalResponse('请先查询，再单独准备写入。'));
      final service = buildService(
        client: OpenAiCompatibleChatClient(dio: dioMock.dio),
        registry: registry,
      );
      final result = await service.sendMessage(
        bookId: defaultBookId,
        text: '查分类并记一笔午餐',
        settings: _settings,
      );
      expect(registry.calls, isEmpty);
      expect(registry.initializeCount, 0);
      expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
      expect(await ledger.listPending(defaultBookId), isEmpty);
      expect(result.structured.actionPlanId, isNull);
      expect(
        await plans.listForConversation(result.conversation.id,
            bookId: defaultBookId),
        isEmpty,
      );
      final secondMessages =
          (dioMock.bodies.last['messages'] as List).cast<Map>();
      final toolMessages =
          secondMessages.where((message) => message['role'] == 'tool').toList();
      expect(
        toolMessages.map((message) => message['tool_call_id']),
        ['call_r', 'call_w'],
      );
      expect(toolMessages.first['content'], contains('mixed_batch'));
      expect(toolMessages.last['content'], contains('mixed_batch'));
    });

    test('rejects a batch that exceeds the remaining tool slots', () async {
      final registry = buildRegistry();
      fakeClient.completeHandler = (request) async {
        if (fakeClient.requests.length == 1) {
          return AiChatResult(
            text: '',
            toolCalls: [
              (wireId: 'call_a', name: 'list_categories', arguments: const {}),
              (
                wireId: 'call_b',
                name: 'list_transactions',
                arguments: const {'limit': 2},
              ),
            ],
          );
        }
        if (fakeClient.requests.length == 2) {
          return AiChatResult(
            text: '',
            toolCalls: [
              (wireId: 'call_c', name: 'list_categories', arguments: const {}),
            ],
          );
        }
        return const AiChatResult(
          text: '{"type":"final","message":"已缩小范围。"}',
        );
      };
      final service = buildService(registry: registry, maxToolRounds: 1);
      final result = await service.sendMessage(
        bookId: defaultBookId,
        text: '查两次',
        settings: _settings,
      );
      expect(registry.initializeCount, 1);
      expect(registry.calls, ['list_categories']);
      expect(result.assistantMessage.content, '已缩小范围。');
    });

    test('repeated identical failed args stop executing and terminate',
        () async {
      final registry = buildRegistry();
      fakeClient.completeHandler = (request) async {
        return const AiChatResult(
          text: '''
{"type":"tool_request","tool":"list_transactions","arguments":{"from":"2026-12-10","to":"2026-12-01"}}
''',
        );
      };
      final service = buildService(registry: registry);
      await expectLater(
        service.sendMessage(
          bookId: defaultBookId,
          text: '查流水',
          settings: _settings,
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.message,
            'message',
            contains('连续提交相同的失败参数'),
          ),
        ),
      );
      expect(registry.calls, ['list_transactions']);
    });

    test('changed filter succeeds after failure and keeps the first error',
        () async {
      fakeClient.completeHandler = (request) async {
        if (fakeClient.requests.length == 1) {
          return const AiChatResult(
            text: '''
{"type":"tool_request","tool":"list_transactions","arguments":{"from":"2026-12-10","to":"2026-12-01"}}
''',
          );
        }
        if (fakeClient.requests.length == 2) {
          return const AiChatResult(
            text: '''
{"type":"tool_request","tool":"list_transactions","arguments":{"from":"2026-12-01","to":"2026-12-11","limit":5}}
''',
          );
        }
        return const AiChatResult(
          text: '{"type":"final","message":"已按新条件查询。"}',
        );
      };
      final service = buildService();
      final result = await service.sendMessage(
        bookId: defaultBookId,
        text: '查 12 月流水',
        settings: _settings,
      );
      expect(result.assistantMessage.content, '已按新条件查询。');
      final messages = await chats.messages(result.conversation.id);
      final toolMessages = messages
          .where((message) => message.role == ChatMessageRole.tool)
          .toList();
      expect(toolMessages, hasLength(2));
      final first = jsonDecode(toolMessages.first.content) as Map;
      expect(first['error_code'], 'invalid_arguments');
      expect(first['next_step'], isNotEmpty);
      final second = jsonDecode(toolMessages.last.content) as Map;
      expect(second['listed_count'], 0);
    });
  });

  test('retry dispatch uses a fresh step and keeps failed plus completed',
      () async {
    final registry = _FlakyCategoriesRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: plans,
      clock: () => clock,
    );
    final runs = AiAgentRunStore(db, clock: () => clock);
    final service = ChatService(
      chatRepository: chats,
      chatClient: fakeClient,
      toolRegistry: registry,
      runStore: runs,
      maxToolRounds: 12,
      clock: () => clock,
    );
    final stop = RunStopSignal();
    fakeClient.completeHandler = (_) async {
      return const AiChatResult(
        text: '{"type":"tool_request","tool":"list_categories","arguments":{}}',
      );
    };
    await expectLater(
      service.sendMessage(
        bookId: defaultBookId,
        text: '查一下分类',
        settings: _settings,
        stopSignal: stop,
        onEvent: (event) {
          if (event.phase == RunEventPhase.replanning) stop.stop();
        },
      ),
      throwsA(isA<ChatRunStoppedException>()),
    );
    expect(registry.calls, 2);
    final conversation = (await chats.listConversations(defaultBookId)).single;
    final run = (await runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    expect(run.toolRounds, 2);
    final steps = await runs.stepsForRun(run.id);
    expect(steps, hasLength(2));
    expect(steps.map((step) => step.stepKey).toSet(), hasLength(2));
    expect(steps.first.status, AiAgentStepStatus.failed);
    expect(steps.last.status, AiAgentStepStatus.completed);
    expect(steps.first.arguments, isEmpty);
  });

  test('prompt states truncation and batch safety rules', () {
    final native = buildChatSystemPrompt(nativeTools: true);
    expect(native, contains('truncated=true'));
    expect(native, contains('listed_count'));
    expect(native, contains('不能证明结果完整'));
    expect(native, contains('混合批次会被整批拒绝'));
    expect(native, contains('最多自动重试一次'));
    expect(native, contains('不得换工具绕过'));
  });
}

class _FlakyCategoriesRegistry extends ChatToolRegistry {
  _FlakyCategoriesRegistry({
    required super.ledgerRepository,
    required super.budgetRepository,
    required super.recurringRepository,
    required super.bookId,
    super.planStore,
    super.clock,
  });

  int calls = 0;

  @override
  Future<ChatToolExecution> execute(
    String tool,
    Map<String, dynamic> arguments, {
    String? conversationId,
    String? turnId,
    bool activateLowRiskMemory = false,
  }) async {
    if (tool == 'list_categories') {
      calls += 1;
      if (calls == 1) {
        throw const ChatToolException('数据库暂时锁定');
      }
    }
    return super.execute(
      tool,
      arguments,
      conversationId: conversationId,
      turnId: turnId,
      activateLowRiskMemory: activateLowRiskMemory,
    );
  }
}
