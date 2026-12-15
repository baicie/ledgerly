// T10 acceptance: the shared mainline runs against a real in-memory Drift
// ledger, the real tool registry/executor and a local native-protocol fixture.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_loop.dart';
import 'package:ledgerly_client/ai/agent/agent_run.dart';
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

const _question = '把本月外卖里分类错误的改成餐饮，再告诉我餐饮预算还剩多少';
const _otherBookId = 'book_t10_other';
final _clock = DateTime(2026, 12, 11, 10);
const _settings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://api.deepseek.com',
  model: 'deepseek-v4-flash',
  autoGenerate: true,
);
const _fallbackSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://t10-fallback.invalid',
  model: 'deepseek-v4-flash-no-tools',
  autoGenerate: true,
);

typedef _Reply = ({int status, Object? data});
typedef _Step = _Reply Function(Map<String, dynamic> body);

class _ModelServer {
  final _script = <_Step>[];
  final bodies = <Map<String, dynamic>>[];
  final sentTools = <String>[];

  late final Dio dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final raw = options.data;
          final body =
              raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
          bodies.add(body);
          final index = bodies.length - 1;
          _Reply reply;
          try {
            reply =
                _script[index < _script.length ? index : _script.length - 1](
                    body);
          } catch (error, stackTrace) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: error,
                stackTrace: stackTrace,
              ),
            );
            return;
          }
          _noteTools(reply);
          if (reply.status >= 200 && reply.status < 300) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: reply.status,
                data: reply.data,
              ),
            );
          } else {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: reply.status,
                  data: reply.data,
                ),
              ),
            );
          }
        },
      ),
    );

  int get maxBytes => bodies
      .map((body) => utf8.encode(jsonEncode(body)).length)
      .fold(0, (largest, bytes) => bytes > largest ? bytes : largest);

  void steps(List<_Step> values) => _script.addAll(values);

  void _noteTools(_Reply reply) {
    final data = reply.data;
    if (data is! Map) return;
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) return;
    final message = (choices.first as Map)['message'];
    if (message is! Map) return;
    final calls = message['tool_calls'];
    if (calls is! List) return;
    for (final call in calls) {
      if (call is! Map) continue;
      final function = call['function'];
      if (function is Map && function['name'] != null) {
        sentTools.add(function['name'].toString());
      }
    }
  }
}

var _callSequence = 0;

String _nextCallId() => 'call_${_callSequence++}';

_Reply _toolReply(List<(String, Map<String, Object?>)> calls) {
  return (
    status: 200,
    data: {
      'choices': [
        {
          'message': {
            'role': 'assistant',
            'content': '',
            'tool_calls': [
              for (final (name, arguments) in calls)
                {
                  'id': _nextCallId(),
                  'type': 'function',
                  'function': {
                    'name': name,
                    'arguments': jsonEncode(arguments),
                  },
                },
            ],
          },
        },
      ],
    },
  );
}

_Reply _finalReply(String text) => (
      status: 200,
      data: {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': text},
          },
        ],
      },
    );

_Reply _legacyFinal(String message) =>
    _finalReply(jsonEncode({'type': 'final', 'message': message}));

_Reply _reads(Map<String, dynamic> _) => _toolReply([
      ('list_categories', const {}),
      (
        'list_transactions',
        const {
          'from': '2026-12-01',
          'to': '2026-12-31',
          'keyword': '外卖',
          'limit': 50,
        },
      ),
    ]);

_Reply _prepareUpdate(Map<String, dynamic> _) => _toolReply([
      (
        'prepare_transaction_update',
        const {
          'selector': {
            'from': '2026-12-01',
            'to': '2026-12-31',
            'category': '外卖',
            'kind': 'expense',
          },
          'patch': {'categoryName': '餐饮'},
        },
      ),
    ]);

_Reply _budgetQuery(Map<String, dynamic> _) =>
    _toolReply([('get_budget_status', const {})]);

_Reply _appliedAnswer(Map<String, dynamic> body) {
  final remaining = _publicFact(body, 'remaining');
  final targetCount = _publicIntFact(body, 'target_count');
  if (_publicFact(body, 'status') != 'applied' || targetCount == null) {
    throw StateError('request did not carry an applied write receipt');
  }
  return _finalReply(
    '已修改 $targetCount 笔，餐饮预算剩余 ${_wholeYuan(remaining)} 元',
  );
}

_Reply _cancelledAnswer(Map<String, dynamic> body) {
  final remaining = _publicFact(body, 'remaining');
  return _finalReply('未做任何修改，餐饮预算剩余 ${_wholeYuan(remaining)} 元');
}

String _publicFact(Map<String, dynamic> body, String key) {
  final pattern = RegExp('"${RegExp.escape(key)}"\\s*:\\s*"([^"]*)"');
  for (final content in _messageContents(body).reversed) {
    final normalized = content.replaceAll(r'\"', '"');
    final match = pattern.firstMatch(normalized);
    if (match != null) return match.group(1)!;
  }
  throw StateError('request did not carry the public fact: $key');
}

int? _publicIntFact(Map<String, dynamic> body, String key) {
  final pattern = RegExp('"${RegExp.escape(key)}"\\s*:\\s*(\\d+)');
  for (final content in _messageContents(body).reversed) {
    final match = pattern.firstMatch(content.replaceAll(r'\"', '"'));
    if (match != null) return int.parse(match.group(1)!);
  }
  return null;
}

int _publicFactCount(Map<String, dynamic> body, String key, String value) {
  final pattern = RegExp(
    '"${RegExp.escape(key)}"\\s*:\\s*"${RegExp.escape(value)}"',
  );
  var count = 0;
  for (final content in _messageContents(body)) {
    count += pattern.allMatches(content.replaceAll(r'\"', '"')).length;
  }
  return count;
}

List<String> _messageContents(Map<String, dynamic> body) {
  final messages = body['messages'];
  if (messages is! List) return const [];
  return [
    for (final message in messages)
      if (message is Map && message['content'] is String)
        message['content'] as String,
  ];
}

Map? _toolPayload(String raw) {
  final decoded = _tryJson(raw);
  if (decoded is! Map) return null;
  final nested = decoded['result'];
  return nested is Map ? nested : decoded;
}

Object? _tryJson(String raw) {
  try {
    return jsonDecode(raw);
  } on FormatException {
    return null;
  }
}

String _wholeYuan(String raw) {
  final amount = double.parse(raw);
  return amount == amount.roundToDouble() ? amount.toStringAsFixed(0) : raw;
}

class _Harness {
  _Harness._({
    required this.db,
    required this.ledger,
    required this.chats,
    required this.plans,
    required this.runs,
    required this.registry,
    required this.executor,
    required this.foodId,
    required this.takeoutId,
  });

  final AppDatabase db;
  final LedgerRepository ledger;
  final ChatRepository chats;
  final AiActionPlanStore plans;
  final AiAgentRunStore runs;
  final ChatToolRegistry registry;
  final AiActionExecutor executor;
  final String foodId;
  final String takeoutId;

  static Future<_Harness> create() async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 't10-device',
    );
    await ledger.seedIfEmpty();
    await db.into(db.books).insert(
          BooksCompanion.insert(
            id: _otherBookId,
            name: 'T10 Other',
            currencyCode: 'CNY',
            createdAt: _clock.toUtc(),
          ),
        );
    await ledger.seedIfEmpty();

    final chats = ChatRepository(db);
    final plans = AiActionPlanStore(db, clock: () => _clock);
    final runs = AiAgentRunStore(db, clock: () => _clock);
    final budgets = LocalBudgetRepository(db);
    final app = LedgerAppService(ledger, budgetRepository: budgets);
    final foodId = accountKeyFood(defaultBookId);
    final takeoutId = await app.createCategory(name: '外卖', type: 'expense');
    final cashId = accountKeyCash(defaultBookId);
    Future<void> expense(String categoryId, int amountMinor, int day) {
      return app.createExpense(
        expenseAccountId: categoryId,
        fundingAccountId: cashId,
        amountMinor: BigInt.from(amountMinor),
        description: '外卖',
        occurredAt: DateTime(2026, 12, day, 12).toUtc(),
      );
    }

    await expense(foodId, 10000, 3);
    await expense(takeoutId, 2000, 5);
    await expense(takeoutId, 2500, 7);
    await app.createBudget(
      id: 't10-food-budget',
      name: '餐饮',
      amountMinor: BigInt.from(50000),
      categoryAccountId: foodId,
    );
    for (final mutation in await ledger.listPending(defaultBookId)) {
      await ledger.removePending(mutation.mutationId);
    }
    final otherApp = LedgerAppService(
      ledger,
      bookId: _otherBookId,
      budgetRepository: budgets,
    );
    await otherApp.createExpense(
      expenseAccountId: accountKeyFood(_otherBookId),
      fundingAccountId: accountKeyCash(_otherBookId),
      amountMinor: BigInt.from(8800),
      description: '其他账本外卖',
      occurredAt: DateTime(2026, 12, 4, 12).toUtc(),
    );

    final registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: budgets,
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: plans,
      clock: () => _clock,
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: budgets,
      clock: () => _clock,
    );
    return _Harness._(
      db: db,
      ledger: ledger,
      chats: chats,
      plans: plans,
      runs: runs,
      registry: registry,
      executor: executor,
      foodId: foodId,
      takeoutId: takeoutId,
    );
  }

  ChatService service(_ModelServer server, {AiAutoPlanExecutor? auto}) {
    return ChatService(
      chatRepository: chats,
      chatClient: OpenAiCompatibleChatClient(dio: server.dio),
      toolRegistry: registry,
      runStore: runs,
      autoExecutePlan: auto,
      clock: () => _clock,
    );
  }

  Future<void> dispose() => db.close();
}

Future<void> _expectBudget(_Harness h, int remainingYuan) async {
  final execution = await h.registry.execute('get_budget_status', const {});
  final rows = (execution.observation.result['budgets'] as List).cast<Map>();
  expect(rows, hasLength(1));
  expect(rows.single['remaining'], '$remainingYuan.00');
}

Future<void> _expectOtherBook(_Harness h) async {
  final rows = await h.ledger.watchSummariesSync(_otherBookId);
  expect(rows, hasLength(1));
  expect(rows.single.amountMinor, BigInt.from(8800));
  expect(rows.single.categoryAccountId, accountKeyFood(_otherBookId));
  expect(rows.single.version, 1);
  expect(await h.ledger.listPending(_otherBookId), hasLength(1));
}

Future<void> _expectDefaultBook(_Harness h, {required bool applied}) async {
  final rows = await h.ledger.watchSummariesSync(defaultBookId);
  expect(rows, hasLength(3));
  expect(
    rows.where((row) => row.categoryAccountId == h.foodId),
    hasLength(applied ? 3 : 1),
  );
  expect(
    rows.where((row) => row.categoryAccountId == h.takeoutId),
    hasLength(applied ? 0 : 2),
  );
  expect(rows.where((row) => row.version == 2), hasLength(applied ? 2 : 0));
  expect(
    rows.fold(BigInt.zero, (total, row) => total + row.amountMinor),
    BigInt.from(14500),
  );
  if (applied) {
    final pending = await h.ledger.listPending(defaultBookId);
    final updated = rows.where((row) => row.version == 2);
    expect(pending, hasLength(2));
    expect(
      pending.every(
        (mutation) =>
            mutation.entityType == 'transaction' &&
            mutation.operation == 'update',
      ),
      isTrue,
    );
    expect(
      pending.map((mutation) => mutation.entityId).toSet(),
      updated.map((row) => row.id).toSet(),
    );
  }
}

Future<void> _expectSingleQuestion(
  _Harness h,
  String conversationId,
) async {
  final messages = await h.chats.messages(conversationId);
  final userMessages =
      messages.where((message) => message.role == ChatMessageRole.user);
  expect(userMessages, hasLength(1));
  expect(userMessages.single.content, _question);
}

void _expectFlowSteps(List<AiAgentStep> steps, {required int receipts}) {
  final tools = steps
      .where((step) => step.toolName != 'auto_execute_action_plan')
      .map((step) => step.toolName)
      .toList();
  expect(tools, hasLength(4));
  expect(tools.toSet(), {
    'list_categories',
    'list_transactions',
    'prepare_transaction_update',
    'get_budget_status',
  });
  expect(
    steps.where((step) => step.stepKey?.startsWith('auto-') ?? false),
    hasLength(receipts),
  );
}

int _receiptCount(AiAgentRun run) =>
    (run.taskSummary['receipts'] as List?)?.length ?? 0;

void main() {
  test(
      'confirmed mainline queries in one native batch, prepares two exact '
      'targets, writes once and answers from the real budget result', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final server = _ModelServer()
      ..steps([_reads, _prepareUpdate, _budgetQuery, _appliedAnswer]);
    final service = h.service(server);
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;

    final pending = await service.sendMessage(
      bookId: defaultBookId,
      text: _question,
      settings: _settings,
    );
    final conversation = pending.conversation;
    final run = (await h.runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    final plan = (await h.plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;

    // Read-only batch: both tools returned by one model response, both results
    // replayed in one follow-up request.
    expect(server.bodies, hasLength(2));
    final toolMessages = [
      for (final message in server.bodies[1]['messages'] as List)
        if (message is Map && message['role'] == 'tool') message,
    ];
    expect(toolMessages, hasLength(2));
    expect(
      toolMessages.map((message) => message['tool_call_id']).toSet(),
      hasLength(2),
    );
    final readPayloads = [
      for (final message in toolMessages)
        _toolPayload(message['content'] as String),
    ];
    expect(
      readPayloads.whereType<Map>().map((payload) => payload['matched_count']),
      contains(3),
    );

    // Waiting for confirmation is never reported as a completed write.
    expect(plan.status, AiActionPlanStatus.awaitingConfirmation);
    expect(plan.targetCount, 2);
    expect(plan.operations, hasLength(2));
    expect(plan.summary, contains('2 笔'));
    expect(pending.assistantMessage.content, contains('确认'));
    expect(pending.assistantMessage.content, isNot(contains('已修改')));
    expect(pending.assistantMessage.content, isNot(contains('355')));
    expect(
        await h.ledger.listPending(defaultBookId), hasLength(pendingAtStart));
    await _expectBudget(h, 400);
    await _expectDefaultBook(h, applied: false);

    await h.executor.confirm(plan.id);
    final appliedPlan = (await h.plans.get(plan.id, bookId: defaultBookId))!;
    expect(appliedPlan.status, AiActionPlanStatus.applied);

    final result = await service.continueAfterConfirmation(
      bookId: defaultBookId,
      planId: plan.id,
      settings: _settings,
    );
    expect(result, isNotNull);
    expect(
      result!.assistantMessage.content,
      '已修改 2 笔，餐饮预算剩余 355 元',
    );

    // The final answer is produced from the real tool result carried in the
    // last model request, not from a mocked final payload.
    expect(_publicFact(server.bodies[3], 'remaining'), '355.00');
    expect(_publicFact(server.bodies[3], 'status'), 'applied');
    expect(_publicIntFact(server.bodies[3], 'target_count'), 2);
    expect(server.bodies, hasLength(4));
    expect(server.sentTools, [
      'list_categories',
      'list_transactions',
      'prepare_transaction_update',
      'get_budget_status',
    ]);

    await _expectDefaultBook(h, applied: true);
    await _expectOtherBook(h);
    await _expectBudget(h, 355);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart + 2),
    );
    await _expectSingleQuestion(h, conversation.id);
    expect(
      jsonEncode(server.bodies[2]),
      contains(_question),
    );

    final completed = (await h.runs.loadRun(run.id))!;
    expect(completed.status, AiAgentRunStatus.completed);
    expect(_receiptCount(completed), 1);
    expect(completed.taskSummary['receipts'], contains(plan.id));
    final steps = await h.runs.stepsForRun(run.id);
    _expectFlowSteps(steps, receipts: 1);

    final maxBytes = server.maxBytes;
    debugPrint(
      'T10 mainline: model_requests=${server.bodies.length} '
      'tools=${steps.where((step) => step.toolName != 'auto_execute_action_plan').length} '
      'max_request_bytes=$maxBytes '
      'pending_delta=${(await h.ledger.listPending(defaultBookId)).length - pendingAtStart}',
    );
    expect(maxBytes, greaterThan(0));
    expect(maxBytes, lessThan(200000));
  });

  test(
      'explicitly authorized autonomous mode writes and answers without a '
      'confirmation card', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final server = _ModelServer()
      ..steps([_reads, _prepareUpdate, _budgetQuery, _appliedAnswer]);
    final service = h.service(
      server,
      auto: (plan) async {
        await h.executor.confirm(plan.id);
        return (await h.plans.get(plan.id, bookId: defaultBookId))!;
      },
    );
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: _question,
      settings: _settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );
    expect(
      result.assistantMessage.content,
      '已修改 2 笔，餐饮预算剩余 355 元',
    );
    expect(result.structured.actionPlanId, isNull);

    final plan = (await h.plans.listForConversation(
      result.conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    expect(plan.status, AiActionPlanStatus.applied);
    expect(server.bodies, hasLength(4));
    expect(server.sentTools, [
      'list_categories',
      'list_transactions',
      'prepare_transaction_update',
      'get_budget_status',
    ]);
    await _expectDefaultBook(h, applied: true);
    await _expectOtherBook(h);
    await _expectBudget(h, 355);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart + 2),
    );

    final run = (await h.runs.runForUserMessage(
      bookId: defaultBookId,
      userMessageId: result.userMessage.id,
    ))!;
    expect(run.status, AiAgentRunStatus.completed);
    expect(_receiptCount(run), 1);
    _expectFlowSteps(await h.runs.stepsForRun(run.id), receipts: 1);
    await _expectSingleQuestion(h, result.conversation.id);
  });

  test(
      'rejecting the card leaves both ledgers untouched, then continues with '
      'read-only facts at 400', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final server = _ModelServer()..steps([_reads, _prepareUpdate]);
    final service = h.service(server);
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;

    final pending = await service.sendMessage(
      bookId: defaultBookId,
      text: _question,
      settings: _settings,
    );
    final conversation = pending.conversation;
    final run = (await h.runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    final plan = (await h.plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    await h.executor.cancel(plan.id);
    expect(
      (await h.plans.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.cancelled,
    );

    final restartedServer = _ModelServer()
      ..steps([_budgetQuery, _cancelledAnswer]);
    final restarted = h.service(restartedServer);
    final result = await restarted.resumeRun(
      bookId: defaultBookId,
      runId: run.id,
      settings: _settings,
    );
    expect(result, isNotNull);
    expect(
      result!.assistantMessage.content,
      '未做任何修改，餐饮预算剩余 400 元',
    );
    expect(server.bodies, hasLength(2));
    expect(restartedServer.bodies, hasLength(2));
    expect(restartedServer.sentTools, ['get_budget_status']);
    await _expectDefaultBook(h, applied: false);
    await _expectOtherBook(h);
    await _expectBudget(h, 400);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart),
    );

    final completed = (await h.runs.loadRun(run.id))!;
    expect(completed.status, AiAgentRunStatus.completed);
    expect(_receiptCount(completed), 0);
    _expectFlowSteps(await h.runs.stepsForRun(run.id), receipts: 0);
    await _expectSingleQuestion(h, conversation.id);
  });

  test(
      'stopping after the plan and resuming continues the same question and '
      'writes exactly once', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final first = _ModelServer()..steps([_reads, _prepareUpdate]);
    final service = h.service(first);
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;
    final stop = RunStopSignal();
    await expectLater(
      service.sendMessage(
        bookId: defaultBookId,
        text: _question,
        settings: _settings,
        stopSignal: stop,
        onEvent: (event) {
          if (event.phase == RunEventPhase.toolFinished &&
              event.tool == 'prepare_transaction_update') {
            stop.stop();
          }
        },
      ),
      throwsA(isA<ChatRunStoppedException>()),
    );
    expect(first.bodies, hasLength(2));
    final conversation =
        (await h.chats.listConversations(defaultBookId)).single;
    final run = (await h.runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    expect(run.status, AiAgentRunStatus.stopped);
    final plan = (await h.plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    expect(plan.status, AiActionPlanStatus.awaitingConfirmation);

    final restartedServer = _ModelServer()
      ..steps([_budgetQuery, _appliedAnswer]);
    final restarted = h.service(restartedServer);
    final card = await restarted.resumeRun(
      bookId: defaultBookId,
      runId: run.id,
      settings: _settings,
    );
    expect(card, isNotNull);
    expect(card!.assistantMessage.content, contains('确认'));
    expect(restartedServer.bodies, isEmpty);
    await _expectSingleQuestion(h, conversation.id);

    await h.executor.confirm(plan.id);
    final result = await restarted.continueAfterConfirmation(
      bookId: defaultBookId,
      planId: plan.id,
      settings: _settings,
    );
    expect(result, isNotNull);
    expect(result!.assistantMessage.content, contains('355 元'));
    expect(restartedServer.bodies, hasLength(2));
    expect(restartedServer.sentTools, ['get_budget_status']);
    await _expectDefaultBook(h, applied: true);
    await _expectOtherBook(h);
    await _expectBudget(h, 355);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart + 2),
    );

    final completed = (await h.runs.loadRun(run.id))!;
    expect(completed.status, AiAgentRunStatus.completed);
    expect(_receiptCount(completed), 1);
    _expectFlowSteps(await h.runs.stepsForRun(run.id), receipts: 1);
    await _expectSingleQuestion(h, conversation.id);
  });

  test(
      'interruption after the write and before the answer lets a fresh '
      'service only re-query the budget', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final first = _ModelServer()..steps([_reads, _prepareUpdate]);
    final service = h.service(first);
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;
    final pending = await service.sendMessage(
      bookId: defaultBookId,
      text: _question,
      settings: _settings,
    );
    final plan = (await h.plans.listForConversation(
      pending.conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    await h.executor.confirm(plan.id);
    expect(first.bodies, hasLength(2));

    final restartedServer = _ModelServer()
      ..steps([_budgetQuery, _appliedAnswer]);
    final restarted = h.service(restartedServer);
    final result = await restarted.continueAfterConfirmation(
      bookId: defaultBookId,
      planId: plan.id,
      settings: _settings,
    );
    expect(result, isNotNull);
    expect(
      result!.assistantMessage.content,
      '已修改 2 笔，餐饮预算剩余 355 元',
    );
    expect(restartedServer.bodies, hasLength(2));
    expect(restartedServer.sentTools, ['get_budget_status']);
    await _expectDefaultBook(h, applied: true);
    await _expectOtherBook(h);
    await _expectBudget(h, 355);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart + 2),
    );

    final run = (await h.runs.runForUserMessage(
      bookId: defaultBookId,
      userMessageId: result.userMessage.id,
    ))!;
    expect(run.status, AiAgentRunStatus.completed);
    expect(_receiptCount(run), 1);
    _expectFlowSteps(await h.runs.stepsForRun(run.id), receipts: 1);
    await _expectSingleQuestion(h, pending.conversation.id);
  });

  test(
      'autonomous apply interrupted before the answer resumes with only the '
      'budget query, one receipt and one write', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final first = _ModelServer()..steps([_reads, _prepareUpdate]);
    final stop = RunStopSignal();
    final service = h.service(
      first,
      auto: (plan) async {
        await h.executor.confirm(plan.id);
        return (await h.plans.get(plan.id, bookId: defaultBookId))!;
      },
    );
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;
    await expectLater(
      service.sendMessage(
        bookId: defaultBookId,
        text: _question,
        settings: _settings.copyWith(
          chatExecutionMode: AiChatExecutionMode.autonomous,
        ),
        stopSignal: stop,
        onEvent: (event) {
          if (event.phase == RunEventPhase.applied) stop.stop();
        },
      ),
      throwsA(isA<ChatRunStoppedException>()),
    );
    final conversation =
        (await h.chats.listConversations(defaultBookId)).single;
    final run = (await h.runs.activeRunForConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    ))!;
    final plan = (await h.plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    expect(plan.status, AiActionPlanStatus.applied);
    expect(first.bodies, hasLength(2));
    expect(_receiptCount(run), 1);

    final restartedServer = _ModelServer()
      ..steps([_budgetQuery, _appliedAnswer]);
    final restarted = h.service(restartedServer);
    final result = await restarted.resumeRun(
      bookId: defaultBookId,
      runId: run.id,
      settings: _settings.copyWith(
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );
    expect(result, isNotNull);
    expect(
      result!.assistantMessage.content,
      '已修改 2 笔，餐饮预算剩余 355 元',
    );
    expect(restartedServer.bodies, hasLength(2));
    expect(restartedServer.sentTools, ['get_budget_status']);
    expect(_publicFactCount(restartedServer.bodies[1], 'status', 'applied'), 1);
    await _expectDefaultBook(h, applied: true);
    await _expectOtherBook(h);
    await _expectBudget(h, 355);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart + 2),
    );
    final completed = (await h.runs.loadRun(run.id))!;
    expect(completed.status, AiAgentRunStatus.completed);
    expect(_receiptCount(completed), 1);
    _expectFlowSteps(await h.runs.stepsForRun(run.id), receipts: 1);
    await _expectSingleQuestion(h, conversation.id);
  });

  test(
      'an explicit tools-unsupported response falls back to text protocol '
      'without touching the ledger', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final server = _ModelServer()
      ..steps([
        (_) => (
              status: 400,
              data: {
                'error': {'message': 'tools are not supported by this model'},
              },
            ),
        (_) => _legacyFinal('当前模型不支持工具，已改用文本回答。'),
      ]);
    final service = h.service(server);
    final pendingAtStart = (await h.ledger.listPending(defaultBookId)).length;

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: _question,
      settings: _fallbackSettings,
    );
    expect(
      result.assistantMessage.content,
      '当前模型不支持工具，已改用文本回答。',
    );
    expect(server.bodies, hasLength(2));
    expect(server.bodies.first.containsKey('tools'), isTrue);
    expect(server.bodies.last.containsKey('tools'), isFalse);
    expect(server.bodies.last['messages'], isA<List>());
    expect(server.sentTools, isEmpty);
    await _expectDefaultBook(h, applied: false);
    await _expectOtherBook(h);
    await _expectBudget(h, 400);
    expect(
      await h.ledger.listPending(defaultBookId),
      hasLength(pendingAtStart),
    );
    expect(
      await h.plans.listForConversation(
        result.conversation.id,
        bookId: defaultBookId,
      ),
      isEmpty,
    );
    await _expectSingleQuestion(h, result.conversation.id);
  });
}
