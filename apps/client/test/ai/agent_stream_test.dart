import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_loop.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_context_builder.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat/stream_decoder.dart';
import 'package:ledgerly_client/ai/chat/tool_protocol.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

const _messagesSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://opencode.ai/zen/go/v1',
  model: 'minimax-m2.5',
  autoGenerate: true,
  provider: AiProviderKind.opencode,
  reasoningLevel: AiReasoningLevel.strict,
);

const _responsesSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://opencode.ai/zen/go/v1',
  model: 'gpt-5.6-luna',
  autoGenerate: true,
  provider: AiProviderKind.opencode,
  reasoningLevel: AiReasoningLevel.strict,
);

const _settings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://api.deepseek.com',
  model: 'deepseek-v4-flash',
  autoGenerate: true,
  reasoningLevel: AiReasoningLevel.strict,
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

  void addOk(Object data) => responses.add(_MockResponse(200, data));
  void addError(int status, Object data) =>
      responses.add(_MockResponse(status, data));
}

ChatToolDefinition _tool(String name) => ChatToolCatalog.requireByName(name);

ToolProtocolSession _session({List<ChatToolDefinition>? tools}) {
  return ToolProtocolSession(
    tools: tools,
    legacySystemPrompt: 'legacy system prompt',
  );
}

AiChatRequest _request(
  AiSettings settings,
  ToolProtocolSession session, {
  bool streaming = false,
  int? maxRequestBytes,
  RunStopSignal? stopSignal,
  void Function(String)? onAnswerDelta,
}) {
  return AiChatRequest(
    settings: settings,
    systemPrompt: 'native system prompt',
    userPrompt: 'user question',
    sessionId: 'conversation-stream',
    protocolSession: session,
    streaming: streaming,
    maxRequestBytes: maxRequestBytes,
    stopSignal: stopSignal,
    onAnswerDelta: onAnswerDelta,
  );
}

ResponseBody _sse(Iterable<String> events) {
  return ResponseBody.fromString(
    events.map((event) => 'data: $event\n\n').join(),
    200,
    headers: {
      'content-type': ['text/event-stream'],
    },
  );
}

Map<String, dynamic> _chatToolCall(
  String id,
  String name,
  String arguments,
) {
  return {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': arguments},
  };
}

Map<String, dynamic> _chatFinal(String text) {
  return {
    'choices': [
      {
        'message': {'role': 'assistant', 'content': text},
      },
    ],
  };
}

void main() {
  test('context windows follow the four reasoning budgets', () {
    expect(ChatContextBuilder.contextWindowBytes(AiReasoningLevel.fast),
        12 * 1024);
    expect(ChatContextBuilder.contextWindowBytes(AiReasoningLevel.balanced),
        24 * 1024);
    expect(ChatContextBuilder.contextWindowBytes(AiReasoningLevel.deep),
        40 * 1024);
    expect(ChatContextBuilder.contextWindowBytes(AiReasoningLevel.strict),
        48 * 1024);
  });
  test('decoder keeps split UTF-8, comments and multiple SSE data lines',
      () async {
    final decoder = StreamDecoder();
    final prefix = utf8.encode(
      ': keepalive\n'
      'data: {"choices":[{"delta":{"content":"',
    );
    final body = utf8.encode(
      '你好"}}]}\n\n'
      'data: {"choices":[{"delta":{"content":"！"},"finish_reason":"stop"}]}\n\n',
    );
    final full = Uint8List.fromList([...prefix, ...body]);
    final split = prefix.length + 1; // inside the UTF-8 bytes for 你.

    final first = decoder.add(full.sublist(0, split));
    final second = decoder.add(full.sublist(split));
    decoder.close();
    final events = [...first, ...second];
    expect(events, hasLength(2));
    final firstChoice =
        (events.first['choices'] as List).first as Map<String, dynamic>;
    expect((firstChoice['delta'] as Map)['content'], '你好');
    final secondChoice =
        (events.last['choices'] as List).first as Map<String, dynamic>;
    expect(secondChoice['finish_reason'], 'stop');
  });

  test('chat streaming joins interleaved calls and validates only at finish',
      () async {
    final mock = _MockDio()
      ..addOk(
        _sse([
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"list_categories","arguments":"{\\"type\\":"}}]}}]}',
          '{"choices":[{"delta":{"tool_calls":[{"index":1,"id":"call_b","type":"function","function":{"name":"list_transactions","arguments":"{\\"limit\\":"}}]}}]}',
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"expense\\"}"}}]}}]}',
          '{"choices":[{"delta":{"tool_calls":[{"index":1,"function":{"arguments":"5}"}}]}}]}',
          '{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}',
          '[DONE]',
        ]),
      )
      ..addOk(
        _sse([
          '{"choices":[{"delta":{"content":"查"}}]}',
          '{"choices":[{"delta":{"content":"完了"}}]}',
          '{"choices":[{"delta":{},"finish_reason":"stop"}]}',
          '[DONE]',
        ]),
      );
    final tools = [_tool('list_categories'), _tool('list_transactions')];
    final session = _session(tools: tools);
    final client = OpenAiCompatibleChatClient(dio: mock.dio);
    final deltas = <String>[];
    final first = await client.complete(
      _request(
        _settings,
        session,
        streaming: true,
        onAnswerDelta: deltas.add,
      ),
    );
    expect(first.toolCalls, hasLength(2));
    expect(first.toolCalls[0].arguments, {'type': 'expense'});
    expect(first.toolCalls[1].arguments, {'limit': 5});
    expect(deltas, isEmpty);
    expect(mock.bodies.first['stream'], isTrue);

    session.addToolResults(const [
      ToolResult(wireId: 'call_a', result: {'categories': []}),
      ToolResult(wireId: 'call_b', result: {'transactions': []}),
    ]);
    session.disableToolsForFinalRequest();
    final second = await client.complete(
      _request(
        _settings,
        session,
        streaming: true,
        onAnswerDelta: deltas.add,
      ),
    );
    expect(second.text, '查完了');
    expect(deltas.join(), '查完了');
    expect(mock.bodies.last['stream'], isTrue);
    expect(mock.bodies.last.containsKey('tools'), isFalse);
    final echoed = (mock.bodies.last['messages'] as List).cast<Map>();
    expect(
      echoed.where((message) => message['role'] == 'tool').length,
      2,
    );
    expect(first.requestBytes, greaterThan(0));
    expect(second.requestBytes, greaterThan(0));
    expect(session.hasPendingToolResults, isFalse);
    expect(session.requestAttempts, 2);
  });

  test('truncated stream discards partial tool arguments', () async {
    final mock = _MockDio()
      ..addOk(
        _sse([
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"list_categories","arguments":"{\\"type\\":"}}]}}]}',
        ]),
      );
    final session = _session(tools: [_tool('list_categories')]);
    await expectLater(
      OpenAiCompatibleChatClient(dio: mock.dio).complete(
        _request(_settings, session, streaming: true),
      ),
      throwsA(
        isA<AiChatException>().having(
          (error) => error.code,
          'code',
          'stream_truncated',
        ),
      ),
    );
    expect(session.hasPendingToolResults, isFalse);
    expect(session.requestAttempts, 1);
  });

  test('stop signal cancels the active stream without adding a turn', () async {
    final listened = Completer<void>();
    final cancelled = Completer<void>();
    final controller = StreamController<Uint8List>(
      onListen: () {
        if (!listened.isCompleted) listened.complete();
      },
      onCancel: () {
        if (!cancelled.isCompleted) cancelled.complete();
      },
    );
    final mock = _MockDio()..addOk(ResponseBody(controller.stream, 200));
    final session = _session(tools: [_tool('list_categories')]);
    final signal = RunStopSignal();
    final future = OpenAiCompatibleChatClient(dio: mock.dio).complete(
      _request(
        _settings,
        session,
        streaming: true,
        stopSignal: signal,
      ),
    );
    controller.add(
      Uint8List.fromList(
        utf8.encode(
          'data: {"choices":[{"delta":{"content":"半"}}]}\n\n',
        ),
      ),
    );
    await listened.future;
    signal.stop();
    await expectLater(
      future,
      throwsA(
        isA<AiChatException>().having(
          (error) => error.code,
          'code',
          'cancelled',
        ),
      ),
    );
    expect(session.hasPendingToolResults, isFalse);
    await cancelled.future.timeout(const Duration(seconds: 1));
    await controller.close();
  });

  test('streaming 400 ResponseBody uses tools capability fallback', () async {
    final mock = _MockDio()
      ..addError(
        400,
        ResponseBody.fromString(
          '{"error":{"message":"Unsupported parameter: tools"}}',
          400,
        ),
      )
      ..addOk(_chatFinal('旧协议回退'));
    final session = _session(tools: [_tool('list_categories')]);
    final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
      _request(_settings, session, streaming: true),
    );
    expect(result.text, '旧协议回退');
    expect(mock.bodies, hasLength(2));
    expect(session.nativeToolsEnabled, isFalse);
    expect(mock.bodies.last.containsKey('tools'), isFalse);
    final messages = (mock.bodies.last['messages'] as List).cast<Map>();
    expect(messages.first['content'], 'legacy system prompt');
  });

  test('native history over budget restarts once from projected prompt',
      () async {
    final mock = _MockDio()
      ..addOk(
        _sse([
          '{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"list_categories","arguments":"{\\"type\\":\\"expense\\"}"}}]}}]}',
          '{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}',
          '[DONE]',
        ]),
      )
      ..addOk(_chatFinal('旧链路已重建'));
    final session = _session(tools: [_tool('list_categories')]);
    final client = OpenAiCompatibleChatClient(dio: mock.dio);
    await client.complete(_request(_settings, session, streaming: true));
    session.addToolResults([
      ToolResult(
        wireId: 'call_a',
        result: {
          'categories': [
            for (var index = 0; index < 80; index++)
              {'name': '分类$index', 'note': 'x' * 60},
          ],
        },
      ),
    ]);
    final rebuilt = await client.complete(
      _request(
        _settings,
        session,
        streaming: true,
        maxRequestBytes: 2048,
      ),
    );
    expect(rebuilt.text, '旧链路已重建');
    expect(session.nativeToolsEnabled, isFalse);
    expect(mock.bodies.last.containsKey('tools'), isFalse);
    final messages = (mock.bodies.last['messages'] as List).cast<Map>();
    expect(messages.any((message) => message['role'] == 'tool'), isFalse);
    expect(utf8.encode(jsonEncode(mock.bodies.last)).length,
        lessThanOrEqualTo(2048));
  });

  test('stream capability fallback retries once and keeps a Map response',
      () async {
    final mock = _MockDio()
      ..addError(400, {
        'error': {'message': 'stream is not supported'},
      })
      ..addOk(_chatFinal('非流式回退'));
    final session = _session(tools: [_tool('list_categories')]);
    final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
      _request(_settings, session, streaming: true),
    );
    expect(result.text, '非流式回退');
    expect(mock.bodies, hasLength(2));
    expect(mock.bodies.first['stream'], isTrue);
    expect(mock.bodies.last.containsKey('stream'), isFalse);
    expect(session.streamDisabled, isTrue);
  });

  test('messages streaming ends only at message_stop', () async {
    final mock = _MockDio()
      ..addOk(
        _sse([
          '{"type":"message_start","message":{"usage":{"input_tokens":10}}}',
          '{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}',
          '{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"完成"}}',
          '{"type":"content_block_stop","index":0}',
          '{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":5}}',
          '{"type":"message_stop"}',
        ]),
      );
    final session = _session()..disableToolsForFinalRequest();
    final deltas = <String>[];
    final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
      _request(
        _messagesSettings,
        session,
        streaming: true,
        onAnswerDelta: deltas.add,
      ),
    );
    expect(result.text, '完成');
    expect(deltas.join(), '完成');
    expect(result.promptTokens, 10);
    expect(result.completionTokens, 5);
  });

  test('responses streaming ends only at response.completed', () async {
    final mock = _MockDio()
      ..addOk(
        _sse([
          '{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"delta":"完成"}',
          '{"type":"response.completed","response":{"output":[{"type":"message","id":"msg_1","role":"assistant","content":[{"type":"output_text","text":"完成"}]}],"usage":{"input_tokens":10,"output_tokens":5}}}',
        ]),
      );
    final session = _session()..disableToolsForFinalRequest();
    final deltas = <String>[];
    final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
      _request(
        _responsesSettings,
        session,
        streaming: true,
        onAnswerDelta: deltas.add,
      ),
    );
    expect(result.text, '完成');
    expect(deltas.join(), '完成');
    expect(result.promptTokens, 10);
    expect(result.completionTokens, 5);
  });

  test('missing usage stays unknown instead of zero', () async {
    final mock = _MockDio()
      ..addOk(
        _sse([
          '{"choices":[{"delta":{"content":"完成"}}]}',
          '{"choices":[{"delta":{},"finish_reason":"stop"}]}',
          '[DONE]',
        ]),
      );
    final session = _session()..disableToolsForFinalRequest();
    final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
      _request(_settings, session, streaming: true),
    );
    expect(result.text, '完成');
    expect(result.promptTokens, isNull);
    expect(result.completionTokens, isNull);
  });

  test('memory off removes old memory history and observations', () {
    final prompt = ChatContextBuilder(
      clock: () => DateTime(2026, 12, 13, 10),
    ).buildUserPrompt(
      question: '问题',
      memoryMode: AiMemoryMode.off,
      history: [
        ChatMessage(
          id: 'memory-message',
          conversationId: 'chat',
          role: ChatMessageRole.tool,
          content: jsonEncode({
            'tool': 'memory_list',
            'result': {'text': 'MEMORY-HISTORY-SECRET'},
          }),
          structuredJson: jsonEncode({
            'tool': 'memory_list',
            'result': {'text': 'MEMORY-HISTORY-SECRET'},
          }),
          createdAt: DateTime(2026, 12, 13, 10),
        ),
      ],
      observations: const [
        ChatToolObservation(
          tool: 'memory_search',
          arguments: {},
          result: {'text': 'MEMORY-OBSERVATION-SECRET'},
        ),
      ],
    );
    expect(prompt, isNot(contains('MEMORY-HISTORY-SECRET')));
    expect(prompt, isNot(contains('MEMORY-OBSERVATION-SECRET')));
  });

  test('chat service aggregates two-round usage into the final message',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerRepository(db, deviceIdLoader: () async => 'stream');
    final app = LedgerAppService(ledger);
    await ledger.seedIfEmpty();
    final chats = ChatRepository(db);
    final plans = AiActionPlanStore(
      db,
      clock: () => DateTime(2026, 12, 13, 10),
    );
    final mock = _MockDio()
      ..addOk({
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                _chatToolCall(
                    'call_a', 'list_categories', '{"type":"expense"}'),
              ],
            },
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
      })
      ..addOk({
        ..._chatFinal('已经查完。'),
        'usage': {'prompt_tokens': 20, 'completion_tokens': 8},
      });
    final service = ChatService(
      chatRepository: chats,
      chatClient: OpenAiCompatibleChatClient(dio: mock.dio),
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
        planStore: plans,
        clock: () => DateTime(2026, 12, 13, 10),
      ),
      clock: () => DateTime(2026, 12, 13, 10),
    );
    await app.createExpense(
      expenseAccountId: accountKeyFood(defaultBookId),
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: BigInt.from(3800),
      description: '午餐',
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );

    final result = await service.sendMessage(
      bookId: defaultBookId,
      text: '看看分类',
      settings: _settings,
    );

    expect(mock.bodies, hasLength(2));
    expect(mock.bodies.every((body) => body['stream'] == true), isTrue);
    expect(result.assistantMessage.content, '已经查完。');
    expect(result.assistantMessage.promptTokens, 30);
    expect(result.assistantMessage.completionTokens, 13);
    final usage = (jsonDecode(result.assistantMessage.structuredJson!)
        as Map)['usage'] as Map;
    expect(usage['known'], isTrue);
    expect(usage['request_bytes'], greaterThan(0));
    expect(usage['prompt_tokens'], 30);
    expect(usage['completion_tokens'], 13);
  });
}
