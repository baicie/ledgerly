import 'dart:convert';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/chat_prompt.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat/tool_protocol.dart';
import 'package:ledgerly_client/ai/chat_client.dart';

const _deepSeekSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://api.deepseek.com',
  model: 'deepseek-v4-flash',
  autoGenerate: true,
);

const _messagesSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://opencode.ai/zen/go/v1',
  model: 'minimax-m2.5',
  autoGenerate: true,
  provider: AiProviderKind.opencode,
);

const _responsesSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://opencode.ai/zen/go/v1',
  model: 'gpt-5.6-luna',
  autoGenerate: true,
  provider: AiProviderKind.opencode,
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
          requests.add(options);
          final raw = options.data;
          bodies.add(
            raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{},
          );
          final index = requests.length - 1;
          final response =
              index < responses.length ? responses[index] : responses.last;
          if (response.statusCode >= 200 && response.statusCode < 300) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: response.statusCode,
                data: response.data,
              ),
            );
          } else {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: response.statusCode,
                  data: response.data,
                ),
              ),
            );
          }
        },
      ),
    );
  }

  final responses = <_MockResponse>[];
  final requests = <RequestOptions>[];
  final bodies = <Map<String, dynamic>>[];
  late final Dio dio = Dio();

  void addOk(Map<String, dynamic> data) {
    responses.add(_MockResponse(200, data));
  }

  void addError(int statusCode, Object? data) {
    responses.add(_MockResponse(statusCode, data));
  }
}

ChatToolDefinition _tool(String name) => ChatToolCatalog.requireByName(name);

ToolProtocolSession _session({
  List<ChatToolDefinition>? tools,
  String? legacySystemPrompt = 'legacy system prompt',
  ToolCapabilityCache? capabilityCache,
  bool Function()? canRetryRequest,
  void Function()? onRequestAttempt,
}) {
  return ToolProtocolSession(
    tools: tools,
    legacySystemPrompt: legacySystemPrompt,
    capabilityCache: capabilityCache,
    canRetryRequest: canRetryRequest,
    onRequestAttempt: onRequestAttempt,
  );
}

AiChatRequest _request({
  required AiSettings settings,
  required ToolProtocolSession session,
  String systemPrompt = 'native system prompt',
  String userPrompt = 'user question',
  AiReasoningLevel? reasoningLevel,
}) {
  return AiChatRequest(
    settings: settings,
    systemPrompt: systemPrompt,
    userPrompt: userPrompt,
    sessionId: 'conversation-1',
    reasoningLevel: reasoningLevel,
    protocolSession: session,
  );
}

Map<String, dynamic> _chatToolCallsResponse(
  List<Map<String, dynamic>> calls, {
  String? content,
  String? reasoningContent,
}) {
  return {
    'choices': [
      {
        'message': {
          'role': 'assistant',
          'content': content,
          if (reasoningContent != null) 'reasoning_content': reasoningContent,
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

Map<String, dynamic> _responsesCallsResponse(
  List<Map<String, dynamic>> calls, {
  bool includeReasoning = true,
}) {
  return {
    'output': [
      if (includeReasoning)
        {
          'type': 'reasoning',
          'id': 'rs_private',
          'summary': [
            {'type': 'summary_text', 'text': 'private reasoning'},
          ],
          'encrypted_content': 'encrypted-private',
        },
      ...calls,
    ],
    'usage': {'input_tokens': 10, 'output_tokens': 5},
  };
}

Map<String, dynamic> _responsesCall(
  String itemId,
  String callId,
  String name,
  String arguments,
) {
  return {
    'type': 'function_call',
    'id': itemId,
    'call_id': callId,
    'name': name,
    'arguments': arguments,
    'status': 'completed',
  };
}

Map<String, dynamic> _responsesFinal(String text) {
  return {
    'output': [
      {
        'type': 'message',
        'id': 'msg_1',
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': text},
        ],
      },
    ],
  };
}

Map<String, dynamic> _messagesCallsResponse(
  List<Map<String, dynamic>> blocks,
) {
  return {
    'content': [
      {
        'type': 'thinking',
        'thinking': 'private thinking',
        'signature': 'private-signature',
      },
      ...blocks,
    ],
    'usage': {'input_tokens': 10, 'output_tokens': 5},
  };
}

Map<String, dynamic> _messagesToolUse(
  String id,
  String name,
  Map<String, dynamic> input,
) {
  return {
    'type': 'tool_use',
    'id': id,
    'name': name,
    'input': input,
  };
}

Map<String, dynamic> _messagesFinal(String text) {
  return {
    'content': [
      {'type': 'text', 'text': text},
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('tool catalog and validation', () {
    test('catalog names exactly match ChatToolRegistry.supportedTools', () {
      expect(ChatToolCatalog.names, ChatToolRegistry.supportedTools);
      expect(ChatToolCatalog.all, hasLength(39));
      expect(ChatToolCatalog.byName, hasLength(39));
      for (final definition in ChatToolCatalog.all) {
        expect(definition.description.trim(), isNotEmpty);
        expect(definition.parameters['type'], 'object');
        expect(definition.parameters['additionalProperties'], isFalse);
        expect(definition.parameters['properties'], isA<Map>());
      }
    });

    test(
        'catalog has explicit schemas for nested selectors, patches and arrays',
        () {
      final update = _tool('prepare_transaction_update');
      final updateProps =
          update.parameters['properties']! as Map<String, Object?>;
      final selector = updateProps['selector']! as Map<String, Object?>;
      final selectorProps = selector['properties']! as Map<String, Object?>;
      expect(selectorProps.keys,
          containsAll(['from', 'to', 'allTime', 'amountYuan']));
      expect(
        (selectorProps['from']! as Map)['pattern'],
        r'^\d{4}-\d{2}-\d{2}$',
      );
      final patch = updateProps['patch']! as Map<String, Object?>;
      final patchProps = patch['properties']! as Map<String, Object?>;
      expect(patchProps.keys,
          containsAll(['occurredAt', 'amountYuan', 'categoryName']));
      expect(patchProps['description'], isA<Map>());

      final split = _tool('prepare_split_expense_create');
      final splitProps =
          split.parameters['properties']! as Map<String, Object?>;
      final splits = splitProps['splits']! as Map<String, Object?>;
      expect(splits['type'], 'array');
      expect(splits['minItems'], 2);
      final splitItems = (splits['items']!
          as Map<String, Object?>)['properties']! as Map<String, Object?>;
      expect(splitItems.keys, containsAll(['categoryName', 'amountYuan']));

      final adjustment = _tool('prepare_adjustment_transaction_create');
      final entries = (adjustment.parameters['properties']!
          as Map<String, Object?>)['entries']! as Map<String, Object?>;
      expect(entries['minItems'], 2);
      expect(entries['items'], isA<Map>());

      for (final noArgs in const [
        'get_account_balance',
        'list_recurring_rules',
        'list_merchant_rules',
      ]) {
        final definition = _tool(noArgs);
        expect(
          (definition.parameters['properties']! as Map).isEmpty,
          isTrue,
        );
      }
    });

    test('read-only flags distinguish query tools from writes and actions', () {
      for (final name in const [
        'get_period_summary',
        'list_transactions',
        'get_budget_status',
        'get_account_balance',
        'list_recurring_rules',
        'list_merchant_rules',
        'list_attachments',
        'list_categories',
        'memory_search',
        'memory_list',
      ]) {
        expect(_tool(name).readOnly, isTrue, reason: name);
      }
      for (final name in const [
        'draft_transaction',
        'open_transactions',
        'prepare_transaction_create',
        'prepare_transaction_update',
        'prepare_transaction_delete',
        'memory_propose',
      ]) {
        expect(_tool(name).readOnly, isFalse, reason: name);
      }
      for (final definition in ChatToolCatalog.all) {
        if (definition.name.startsWith('prepare_')) {
          expect(definition.readOnly, isFalse, reason: definition.name);
        }
      }
    });

    test('availableChatTools filters memory tools and enabled set', () {
      final all = availableChatTools();
      expect(all, hasLength(39));
      final withoutMemory = availableChatTools(memoryMode: AiMemoryMode.off);
      expect(withoutMemory, hasLength(36));
      expect(
        withoutMemory.map((tool) => tool.name).where(
              (name) => name.startsWith('memory_'),
            ),
        isEmpty,
      );
      final noStore = availableChatTools(memoryStoreAvailable: false);
      expect(noStore, hasLength(36));
      final subset = availableChatTools(
        enabledTools: const {'list_categories', 'memory_search'},
      );
      expect(
        subset.map((tool) => tool.name).toList(),
        ['list_categories', 'memory_search'],
      );
      final offSubset = availableChatTools(
        memoryMode: AiMemoryMode.off,
        enabledTools: const {'list_categories', 'memory_search'},
      );
      expect(offSubset.map((tool) => tool.name).toList(), ['list_categories']);
    });

    test('all 39 tools accept representative valid arguments', () {
      final samples = <String, Map<String, dynamic>>{
        'get_period_summary': {
          'from': '2026-12-01',
          'to': '2026-12-31',
          'category': '餐饮',
          'comparePrevious': true,
        },
        'list_transactions': {
          'from': '2026-12-01',
          'to': '2026-12-31',
          'allTime': false,
          'category': '餐饮',
          'keyword': '外卖',
          'kind': 'expense',
          'minAmountYuan': '0',
          'maxAmountYuan': '100.50',
          'limit': 50,
        },
        'get_budget_status': {'month': '2026-12'},
        'get_account_balance': <String, dynamic>{},
        'list_recurring_rules': <String, dynamic>{},
        'list_merchant_rules': <String, dynamic>{},
        'list_attachments': {'transactionId': 'tx-1'},
        'list_categories': {'type': 'expense'},
        'draft_transaction': {
          'occurredAt': '2026-12-10',
          'amount': '12.50',
          'description': '午餐',
          'kind': 'expense',
          'categoryName': '餐饮',
          'accountName': '现金',
        },
        'open_transactions': {
          'from': '2026-12-01',
          'to': '2026-12-31',
          'category': '餐饮',
          'keyword': '外卖',
          'kind': 'expense',
          'limit': 20,
        },
        'prepare_transaction_create': {
          'occurredAt': '2026-12-10',
          'amountYuan': '12.50',
          'description': '午餐',
          'kind': 'expense',
          'categoryName': '餐饮',
          'accountName': '现金',
        },
        'prepare_split_expense_create': {
          'occurredAt': '2026-12-10',
          'description': '拆分',
          'accountName': '现金',
          'splits': [
            {'categoryName': '餐饮', 'amountYuan': '10.00'},
            {'categoryName': '交通', 'amountYuan': '5.50'},
          ],
        },
        'prepare_refund_create': {
          'occurredAt': '2026-12-10',
          'amountYuan': '8.00',
          'description': '退款',
          'categoryName': '餐饮',
          'accountName': '现金',
        },
        'prepare_transaction_update': {
          'selector': {
            'from': '2026-12-01',
            'to': '2026-12-31',
            'allTime': false,
            'amountYuan': '12.50',
            'keyword': '外卖',
            'category': '餐饮',
            'account': '现金',
            'kind': 'expense',
            'candidateReference': 'candidate-1',
          },
          'patch': {
            'occurredAt': '2026-12-11',
            'amountYuan': '13.00',
            'description': '新备注',
            'categoryName': '餐饮',
            'accountName': '现金',
          },
        },
        'prepare_transaction_delete': {
          'selector': {
            'from': '2026-12-01',
            'to': '2026-12-31',
            'amountYuan': '12.50',
            'candidateReference': 'candidate-1',
          },
        },
        'prepare_transaction_restore': {
          'selector': {
            'from': '2026-12-01',
            'to': '2026-12-31',
            'allTime': true,
            'amountYuan': '12.50',
            'keyword': '外卖',
            'kind': 'expense',
          },
        },
        'prepare_adjustment_transaction_create': {
          'occurredAt': '2026-12-10',
          'description': '调整',
          'entries': [
            {'accountName': '现金', 'amountYuan': '-10.00'},
            {'accountName': '餐饮', 'amountYuan': '10.00'},
          ],
        },
        'prepare_budget_create': {
          'amountYuan': '500.00',
          'name': '餐饮预算',
          'categoryName': '餐饮',
        },
        'prepare_budget_update': {
          'selector': {'budgetName': '餐饮预算'},
          'patch': {
            'name': '新预算',
            'amountYuan': '600.00',
            'categoryName': '餐饮',
          },
        },
        'prepare_budget_delete': {
          'selector': {'categoryName': '餐饮'},
        },
        'prepare_category_create': {
          'name': '饮品',
          'type': 'expense',
          'parentCategoryName': '餐饮',
        },
        'prepare_category_update': {
          'selector': {'categoryName': '餐饮', 'type': 'expense'},
          'patch': {
            'name': '吃饭',
            'parentCategoryName': null,
            'makeRoot': true,
          },
        },
        'prepare_category_delete': {
          'selector': {'categoryName': '餐饮'},
        },
        'prepare_category_merge': {
          'selector': {'categoryName': '餐饮'},
          'targetCategoryName': '吃饭',
        },
        'prepare_account_create': {
          'name': '旅行基金',
          'type': 'asset',
        },
        'prepare_account_update': {
          'selector': {'accountName': '现金'},
          'patch': {'name': '钱包'},
        },
        'prepare_account_archive': {
          'selector': {'accountName': '现金'},
        },
        'prepare_account_merge': {
          'selector': {'accountName': '现金'},
          'targetAccountName': '银行卡',
        },
        'prepare_recurring_rule_create': {
          'name': '房租',
          'amountYuan': '2000.00',
          'kind': 'expense',
          'categoryName': '住房',
          'accountName': '银行卡',
          'dayOfMonth': 5,
        },
        'prepare_recurring_rule_update': {
          'selector': {'ruleName': '房租'},
          'patch': {
            'name': '新房租',
            'amountYuan': '2200.00',
            'categoryName': '住房',
            'accountName': '银行卡',
            'dayOfMonth': 6,
            'active': false,
          },
        },
        'prepare_recurring_rule_delete': {
          'selector': {'ruleName': '房租'},
        },
        'prepare_merchant_rule_create': {
          'needles': ['外卖', '美团'],
          'categoryName': '餐饮',
          'type': 'expense',
        },
        'prepare_merchant_rule_update': {
          'selector': {'needle': '外卖'},
          'patch': {
            'needles': '饿了么，美团',
            'categoryName': '餐饮',
          },
        },
        'prepare_merchant_rule_delete': {
          'selector': {'needle': '外卖'},
        },
        'prepare_attachment_delete': {'fileName': '发票.pdf'},
        'prepare_attachment_relink': {
          'fileName': '发票.pdf',
          'selector': {'candidateReference': 'candidate-1'},
        },
        'memory_search': {'limit': 10},
        'memory_propose': {
          'kind': 'categoryPreference',
          'key': 'coffee',
          'displayText': '咖啡归到饮品',
          'value': {'category_name': '饮品'},
          'scope': 'book',
          'confidence': 0.8,
        },
        'memory_list': {'status': 'active', 'limit': 20},
      };
      expect(samples.keys.toSet(), ChatToolCatalog.names);
      for (final entry in samples.entries) {
        expect(
          () => ChatToolCatalog.validateArguments(entry.key, entry.value),
          returnsNormally,
          reason: entry.key,
        );
      }
    });

    test(
        'dates, amount strings, nested selector/patch and split arrays validate',
        () {
      void rejects(
        String tool,
        Map<String, dynamic> arguments, {
        String? code,
      }) {
        expect(
          () => ChatToolCatalog.validateArguments(tool, arguments),
          throwsA(
            isA<ToolProtocolException>().having(
              (error) => error.code,
              'code',
              code ?? isNotEmpty,
            ),
          ),
          reason: '$tool $arguments',
        );
      }

      rejects('list_transactions', {'from': '2026-02-30'},
          code: 'invalid_arguments');
      rejects('get_period_summary', {'to': '2026/12/31'},
          code: 'invalid_arguments');
      rejects('get_period_summary', {'from': '2025-01-01', 'to': '2026-12-31'});
      rejects('get_budget_status', {'month': '2026-13'});
      rejects(
        'prepare_transaction_create',
        {'amountYuan': '12.345', 'categoryName': '餐饮', 'accountName': '现金'},
      );
      rejects(
        'prepare_transaction_create',
        {'amountYuan': 12, 'categoryName': '餐饮', 'accountName': '现金'},
      );
      rejects(
        'prepare_transaction_create',
        {'amountYuan': '0', 'categoryName': '餐饮', 'accountName': '现金'},
      );
      rejects('list_transactions', {'minAmountYuan': '-1'});
      rejects('list_transactions', {
        'minAmountYuan': '10',
        'maxAmountYuan': '5',
      });
      rejects(
        'prepare_transaction_update',
        {
          'selector': {'unknown': true},
          'patch': {'description': 'x'},
        },
        code: 'unknown_argument',
      );
      rejects(
        'prepare_transaction_update',
        {
          'selector': {'amountYuan': '0'},
          'patch': {'description': 'x'},
        },
      );
      rejects(
        'prepare_transaction_update',
        {
          'selector': {},
          'patch': <String, dynamic>{},
        },
      );
      rejects(
        'prepare_transaction_update',
        {
          'selector': {},
          'patch': {'note': 'x'},
        },
        code: 'unknown_argument',
      );
      rejects(
        'prepare_transaction_update',
        {
          'selector': {},
          'patch': {'description': 'a' * 121},
        },
      );
      rejects(
        'prepare_transaction_delete',
        <String, dynamic>{},
      );
      rejects(
        'prepare_split_expense_create',
        {
          'accountName': '现金',
          'splits': [
            {'categoryName': '餐饮', 'amountYuan': '10'},
          ],
        },
      );
      rejects(
        'prepare_split_expense_create',
        {
          'accountName': '现金',
          'amountYuan': '10',
          'splits': [
            {'categoryName': '餐饮', 'amountYuan': '10'},
            {'categoryName': '交通', 'amountYuan': '5'},
          ],
        },
        code: 'invalid_arguments',
      );
      rejects(
        'prepare_split_expense_create',
        {
          'accountName': '现金',
          'splits': [
            {'categoryName': '餐饮', 'amountYuan': '0'},
            {'categoryName': '交通', 'amountYuan': '5'},
          ],
        },
      );
      rejects(
        'prepare_adjustment_transaction_create',
        {
          'entries': [
            {'accountName': '现金', 'amountYuan': '-10.00'},
            {'accountName': '餐饮', 'amountYuan': '9.00'},
          ],
        },
      );
      rejects(
        'prepare_adjustment_transaction_create',
        {
          'entries': [
            {'accountName': '现金', 'amountYuan': '0'},
            {'accountName': '餐饮', 'amountYuan': '0'},
          ],
        },
      );
      rejects(
        'prepare_budget_create',
        {
          'amountYuan': '500',
          'categoryName': '餐饮',
          'allExpenses': true,
        },
      );
      rejects(
        'prepare_budget_create',
        {'amountYuan': '500'},
      );
      rejects(
        'prepare_budget_update',
        {
          'selector': {'budgetName': '餐饮'},
          'patch': {'amountYuan': '500', 'deltaYuan': '100'},
        },
      );
      rejects(
        'prepare_merchant_rule_create',
        {'needles': ' , ', 'categoryName': '餐饮'},
      );
      rejects(
        'memory_propose',
        {
          'kind': 'categoryPreference',
          'key': 'k',
          'displayText': 'v',
          'value': <String, dynamic>{},
          'confidence': 2,
        },
      );
    });

    test('unknown tools and extra permission fields are rejected', () {
      expect(
        () => ChatToolCatalog.validateArguments('drop_all', const {}),
        throwsA(
          isA<ToolProtocolException>().having(
            (error) => error.code,
            'code',
            'unknown_tool',
          ),
        ),
      );
      expect(
        () => ChatToolCatalog.validateArguments(
          'list_transactions',
          const {'limit': 5, 'approved': true},
        ),
        throwsA(
          isA<ToolProtocolException>().having(
            (error) => error.code,
            'code',
            'forbidden_field',
          ),
        ),
      );
      expect(
        () => ChatToolCatalog.validateArguments(
          'prepare_transaction_update',
          const {
            'selector': {'category': '餐饮'},
            'patch': {'description': 'x', 'confirmed': true},
          },
        ),
        throwsA(
          isA<ToolProtocolException>().having(
            (error) => error.code,
            'code',
            'forbidden_field',
          ),
        ),
      );
    });
  });

  group('prompt modes', () {
    test('legacy prompt keeps JSON protocol and full tool catalog', () {
      final prompt = buildChatSystemPrompt();
      expect(prompt, contains('你只能输出一个 JSON 对象'));
      expect(prompt, contains('输出只能是以下两种之一'));
      expect(prompt, contains('1. get_period_summary'));
      expect(prompt, contains('39. memory_list'));
      expect(prompt, contains('最多可连续执行 12 轮工具'));
      expect(prompt, contains('candidate-xxx'));
      expect(prompt, contains('memory_propose'));
    });

    test('native prompt removes duplicate catalog and JSON-only constraint',
        () {
      final prompt = buildChatSystemPrompt(nativeTools: true);
      expect(prompt, isNot(contains('你只能输出一个 JSON 对象')));
      expect(prompt, isNot(contains('输出只能是以下两种之一')));
      expect(prompt, isNot(contains('可用工具（arguments 必须是 JSON 对象）')));
      expect(prompt, isNot(contains('1. get_period_summary')));
      expect(prompt, contains('原生工具调用'));
      expect(prompt, contains('禁止询问'));
      expect(prompt, contains('candidate-xxx'));
      expect(prompt, contains('最多可连续执行 12 轮工具'));
    });

    test('force final text and memory filtering follow the selected mode', () {
      final legacyFinal = buildChatSystemPrompt(forceFinal: true);
      expect(legacyFinal, contains('直接输出 final JSON'));
      final nativeFinal = buildChatSystemPrompt(
        forceFinal: true,
        nativeTools: true,
      );
      expect(nativeFinal, isNot(contains('输出 final JSON')));
      expect(nativeFinal, contains('不要再调用工具'));

      final disabledCatalog = chatToolCatalogFor(memoryEnabled: false);
      expect(disabledCatalog, contains('36. prepare_attachment_relink'));
      expect(disabledCatalog, isNot(contains('memory_search')));
      expect(disabledCatalog, isNot(contains('memory_propose')));
      expect(disabledCatalog, isNot(contains('memory_list')));
      final disabledPrompt = buildChatSystemPrompt(
        memoryEnabled: false,
        nativeTools: false,
      );
      expect(disabledPrompt, isNot(contains('memory_propose')));
      expect(disabledPrompt, contains('当前记忆功能已关闭'));
      final nativePrompt = buildChatSystemPrompt(
        memoryEnabled: false,
        nativeTools: true,
      );
      expect(nativePrompt, isNot(contains('memory_propose')));
      expect(nativePrompt, contains('当前记忆功能已关闭'));
    });
  });

  group('three native protocols', () {
    test('Chat Completions runs two calls, matching results and final answer',
        () async {
      final mock = _MockDio();
      mock.addOk(
        _chatToolCallsResponse(
          [
            _chatCall('call_a', 'list_categories', '{"type":"expense"}'),
            _chatCall(
              'call_b',
              'list_transactions',
              '{"from":"2026-12-01","to":"2026-12-31","limit":10}',
            ),
          ],
          content: '我先查一下',
          reasoningContent: 'private-thought',
        ),
      );
      mock.addOk(
        {
          ..._chatFinal('查完了'),
          'usage': {'prompt_tokens': 20, 'completion_tokens': 6},
        },
      );
      final tools = [_tool('list_categories'), _tool('list_transactions')];
      final session = _session(tools: tools);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      final request = _request(settings: _deepSeekSettings, session: session);

      final first = await client.complete(request);
      expect(first.hasToolCalls, isTrue);
      expect(first.text, '我先查一下');
      expect(first.toolCalls, hasLength(2));
      expect(first.toolCalls[0].wireId, 'call_a');
      expect(first.toolCalls[0].name, 'list_categories');
      expect(first.toolCalls[0].arguments, {'type': 'expense'});
      expect(first.toolCalls[1].wireId, 'call_b');
      expect(first.toolCalls[1].name, 'list_transactions');
      expect(first.toolCalls.toString(), isNot(contains('private-thought')));
      expect(mock.requests.first.uri.path, '/chat/completions');
      final firstBody = mock.bodies.first;
      final sentTools = firstBody['tools']! as List;
      expect(sentTools, hasLength(2));
      final firstTool = sentTools.first as Map;
      expect(firstTool['type'], 'function');
      final function = firstTool['function']! as Map;
      expect(function['name'], 'list_categories');
      expect(function['description'], isNotEmpty);
      final parameters = function['parameters']! as Map;
      expect(parameters['additionalProperties'], isFalse);
      expect((parameters['properties']! as Map).containsKey('type'), isTrue);
      expect(firstBody.containsKey('tool_choice'), isFalse);

      session.addToolResults(const [
        ToolResult(wireId: 'call_a', result: {'categories': []}),
        ToolResult(wireId: 'call_b', result: {'transactions': []}),
      ]);
      session.addToolResults(const [
        ToolResult(wireId: 'call_a', result: {'categories': []}),
      ]);
      final second = await client.complete(request);
      expect(second.toolCalls, isEmpty);
      expect(second.text, '查完了');
      expect(second.promptTokens, 20);
      expect(second.completionTokens, 6);

      final secondMessages = (mock.bodies[1]['messages']! as List).cast<Map>();
      expect(secondMessages[0]['role'], 'system');
      expect(secondMessages[1]['role'], 'user');
      final assistant = secondMessages[2];
      expect(assistant['role'], 'assistant');
      expect(assistant['content'], '我先查一下');
      expect(assistant['reasoning_content'], 'private-thought');
      final echoCalls = (assistant['tool_calls']! as List).cast<Map>();
      expect(
        echoCalls.map((call) => call['id']).toList(),
        ['call_a', 'call_b'],
      );
      final toolMessages =
          secondMessages.where((message) => message['role'] == 'tool').toList();
      expect(toolMessages, hasLength(2));
      expect(toolMessages[0]['tool_call_id'], 'call_a');
      expect(jsonDecode(toolMessages[0]['content'] as String), {
        'categories': [],
      });
      expect(toolMessages[1]['tool_call_id'], 'call_b');
      expect(session.requestAttempts, 2);
      expect(mock.requests, hasLength(2));

      final freshMock = _MockDio()..addOk(_chatFinal('fresh'));
      final freshSession = _session(tools: tools);
      await OpenAiCompatibleChatClient(dio: freshMock.dio).complete(
        _request(settings: _deepSeekSettings, session: freshSession),
      );
      expect(
        jsonEncode(freshMock.bodies.first),
        isNot(contains('private-thought')),
      );
    });

    test('Responses preserves reasoning and function_call items, uses call_id',
        () async {
      final mock = _MockDio();
      mock.addOk(
        _responsesCallsResponse([
          _responsesCall(
            'fc_item_a',
            'call_a',
            'list_categories',
            '{"type":"expense"}',
          ),
          _responsesCall(
            'fc_item_b',
            'call_b',
            'list_transactions',
            '{"limit":5}',
          ),
        ]),
      );
      mock.addOk(_responsesFinal('完成了'));
      final tools = [_tool('list_categories'), _tool('list_transactions')];
      final session = _session(tools: tools);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      final request = _request(
        settings: _responsesSettings,
        session: session,
      );

      final first = await client.complete(request);
      expect(first.text, isEmpty);
      expect(first.toolCalls, hasLength(2));
      expect(first.toolCalls[0].wireId, 'call_a');
      expect(first.toolCalls[1].wireId, 'call_b');
      expect(first.toolCalls.toString(), isNot(contains('encrypted-private')));
      expect(mock.requests.first.uri.path, '/zen/go/v1/responses');
      final sentTools = mock.bodies.first['tools']! as List;
      expect(sentTools, hasLength(2));
      final firstTool = sentTools.first as Map;
      expect(firstTool['type'], 'function');
      expect(firstTool['name'], 'list_categories');
      expect(firstTool['input_schema'], isNull);
      expect(firstTool['parameters'], isA<Map>());
      expect(mock.bodies.first['input'], isA<List>());

      session.addToolResults(const [
        ToolResult(wireId: 'call_a', result: {'categories': []}),
        ToolResult(wireId: 'call_b', result: {'transactions': []}),
      ]);
      session.addToolResults(const [
        ToolResult(wireId: 'call_b', result: {'transactions': []}),
      ]);
      final second = await client.complete(request);
      expect(second.toolCalls, isEmpty);
      expect(second.text, '完成了');
      final input = (mock.bodies[1]['input']! as List).cast<Map>();
      expect(input.first['role'], 'user');
      final reasoning = input.where((item) => item['type'] == 'reasoning');
      expect(reasoning, hasLength(1));
      expect(reasoning.single['encrypted_content'], 'encrypted-private');
      final echoedCalls =
          input.where((item) => item['type'] == 'function_call').toList();
      expect(echoedCalls, hasLength(2));
      expect(echoedCalls[0]['id'], 'fc_item_a');
      final outputs = input
          .where((item) => item['type'] == 'function_call_output')
          .toList();
      expect(outputs, hasLength(2));
      expect(outputs[0]['call_id'], 'call_a');
      expect(outputs[1]['call_id'], 'call_b');
      expect(
        outputs.map((item) => item['call_id']).toList(),
        isNot(contains('fc_item_a')),
      );
      expect(jsonDecode(outputs[0]['output'] as String), {'categories': []});
      expect(mock.requests, hasLength(2));
    });

    test(
        'Messages preserves assistant tool_use and returns tool_results in one user message',
        () async {
      final mock = _MockDio();
      mock.addOk(
        _messagesCallsResponse([
          _messagesToolUse(
            'toolu_a',
            'list_categories',
            {'type': 'expense'},
          ),
          _messagesToolUse(
            'toolu_b',
            'list_transactions',
            {'limit': 5},
          ),
        ]),
      );
      mock.addOk(_messagesFinal('完成了'));
      final tools = [_tool('list_categories'), _tool('list_transactions')];
      final session = _session(tools: tools);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      final request = _request(
        settings: _messagesSettings,
        session: session,
      );

      final first = await client.complete(request);
      expect(first.text, isEmpty);
      expect(first.toolCalls, hasLength(2));
      expect(first.toolCalls[0].wireId, 'toolu_a');
      expect(first.toolCalls[1].wireId, 'toolu_b');
      expect(first.toolCalls.toString(), isNot(contains('private thinking')));
      expect(mock.requests.first.uri.path, '/zen/go/v1/messages');
      final sentTools = mock.bodies.first['tools']! as List;
      expect(sentTools, hasLength(2));
      final firstTool = sentTools.first as Map;
      expect(firstTool['name'], 'list_categories');
      expect(firstTool['input_schema'], isA<Map>());
      expect(firstTool['parameters'], isNull);
      expect(
        (firstTool['input_schema']! as Map)['additionalProperties'],
        isFalse,
      );

      session.addToolResults(const [
        ToolResult(wireId: 'toolu_a', result: {'categories': []}),
        ToolResult(wireId: 'toolu_b', result: {'transactions': []}),
      ]);
      session.addToolResults(const [
        ToolResult(wireId: 'toolu_a', result: {'categories': []}),
      ]);
      final second = await client.complete(request);
      expect(second.toolCalls, isEmpty);
      expect(second.text, '完成了');
      final messages = (mock.bodies[1]['messages']! as List).cast<Map>();
      expect(messages, hasLength(3));
      expect(messages[0]['role'], 'user');
      expect(messages[1]['role'], 'assistant');
      final assistantBlocks = (messages[1]['content']! as List).cast<Map>();
      final echoedToolUses = assistantBlocks
          .where((block) => block['type'] == 'tool_use')
          .toList();
      expect(echoedToolUses, hasLength(2));
      expect(echoedToolUses[0]['id'], 'toolu_a');
      expect(echoedToolUses[1]['id'], 'toolu_b');
      expect(
        assistantBlocks.any((block) => block['type'] == 'thinking'),
        isTrue,
      );
      expect(messages[2]['role'], 'user');
      final resultBlocks = (messages[2]['content']! as List).cast<Map>();
      expect(resultBlocks, hasLength(2));
      expect(resultBlocks[0]['type'], 'tool_result');
      expect(resultBlocks[0]['tool_use_id'], 'toolu_a');
      expect(jsonDecode(resultBlocks[0]['content'] as String), {
        'categories': [],
      });
      expect(resultBlocks[1]['tool_use_id'], 'toolu_b');
      expect(resultBlocks[0].containsKey('is_error'), isFalse);
      expect(mock.requests, hasLength(2));
    });

    test('Messages marks tool_result errors explicitly', () async {
      final mock = _MockDio();
      mock.addOk(
        _messagesCallsResponse([
          _messagesToolUse('toolu_a', 'list_categories', {}),
        ]),
      );
      mock.addOk(_messagesFinal('失败说明'));
      final session = _session(tools: [_tool('list_categories')]);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      final request = _request(settings: _messagesSettings, session: session);
      await client.complete(request);
      session.addToolResults(const [
        ToolResult(
          wireId: 'toolu_a',
          result: {'error': '本地工具失败'},
          isError: true,
        ),
      ]);
      await client.complete(request);
      final messages = (mock.bodies[1]['messages']! as List).cast<Map>();
      final resultBlocks = ((messages[2]['content']! as List).cast<Map>());
      expect(resultBlocks.single['is_error'], isTrue);
      expect(resultBlocks.single['tool_use_id'], 'toolu_a');
    });

    test('responses with calls are never final even if companion text exists',
        () async {
      for (final settings in const [
        _deepSeekSettings,
        _responsesSettings,
        _messagesSettings,
      ]) {
        final mock = _MockDio();
        switch (settings.wireProtocol) {
          case AiWireProtocol.chatCompletions:
            mock.addOk(
              _chatToolCallsResponse(
                [_chatCall('call_a', 'list_categories', '{}')],
                content: 'this is not final',
              ),
            );
          case AiWireProtocol.responses:
            mock.addOk({
              'output': [
                {
                  'type': 'message',
                  'role': 'assistant',
                  'content': [
                    {'type': 'output_text', 'text': 'this is not final'},
                  ],
                },
                _responsesCall(
                  'fc_a',
                  'call_a',
                  'list_categories',
                  '{}',
                ),
              ],
            });
          case AiWireProtocol.messages:
            mock.addOk({
              'content': [
                {'type': 'text', 'text': 'this is not final'},
                _messagesToolUse('call_a', 'list_categories', {}),
              ],
            });
        }
        final session = _session(tools: [_tool('list_categories')]);
        final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
          _request(settings: settings, session: session),
        );
        expect(result.hasToolCalls, isTrue, reason: settings.wireProtocol.name);
        expect(result.toolCalls, hasLength(1));
        expect(session.hasPendingToolResults, isTrue);
      }
    });

    test('native final text without calls returns the answer', () async {
      final mock = _MockDio();
      mock.addOk(_chatFinal('纯文本回答'));
      final session = _session(tools: [_tool('list_categories')]);
      final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
        _request(settings: _deepSeekSettings, session: session),
      );
      expect(result.toolCalls, isEmpty);
      expect(result.text, '纯文本回答');
    });

    test('memory-off sessions do not send memory tool definitions', () async {
      final settings = _deepSeekSettings.copyWith(memoryMode: AiMemoryMode.off);
      final session = ToolProtocolSession.forSettings(
        settings: settings,
        legacySystemPrompt: 'legacy',
      );
      expect(session.tools.map((tool) => tool.name),
          isNot(contains('memory_search')));
      final mock = _MockDio()..addOk(_chatFinal('ok'));
      await OpenAiCompatibleChatClient(dio: mock.dio).complete(
        _request(settings: settings, session: session),
      );
      final toolsJson = jsonEncode(mock.bodies.first['tools']);
      expect(toolsJson, isNot(contains('memory_search')));
      expect(toolsJson, isNot(contains('memory_propose')));
      expect(toolsJson, isNot(contains('memory_list')));
      expect(toolsJson, contains('list_transactions'));
    });
  });

  group('protocol rejection and fallback', () {
    test('invalid Chat Completions responses are rejected before tool return',
        () async {
      Future<void> rejects(
        Map<String, dynamic> response, {
        required String code,
      }) async {
        final mock = _MockDio()..addOk(response);
        final session = _session(
          tools: [_tool('list_categories'), _tool('list_transactions')],
        );
        await expectLater(
          OpenAiCompatibleChatClient(dio: mock.dio).complete(
            _request(settings: _deepSeekSettings, session: session),
          ),
          throwsA(
            isA<AiChatException>().having(
              (error) => error.code,
              'code',
              code,
            ),
          ),
        );
        expect(mock.requests, hasLength(1));
        expect(session.hasPendingToolResults, isFalse);
      }

      await rejects(
        _chatToolCallsResponse([
          {
            'type': 'function',
            'function': {'name': 'list_categories', 'arguments': '{}'},
          },
        ]),
        code: 'missing_tool_call_id',
      );
      await rejects(
        _chatToolCallsResponse([
          _chatCall('dup', 'list_categories', '{}'),
          _chatCall('dup', 'list_categories', '{}'),
        ]),
        code: 'duplicate_tool_call_id',
      );
      await rejects(
        _chatToolCallsResponse([
          _chatCall('call_a', 'list_categories', '{bad'),
        ]),
        code: 'invalid_arguments',
      );
      await rejects(
        _chatToolCallsResponse([
          _chatCall('call_a', 'list_categories', '[]'),
        ]),
        code: 'invalid_arguments',
      );
      await rejects(
        _chatToolCallsResponse([
          _chatCall('call_a', 'unknown_tool', '{}'),
        ]),
        code: 'unknown_tool',
      );
      await rejects(
        _chatToolCallsResponse([
          _chatCall(
            'call_a',
            'list_transactions',
            '{"limit":51}',
          ),
        ]),
        code: 'invalid_arguments',
      );
      await rejects(
        _chatToolCallsResponse([
          {
            ..._chatCall('call_a', 'list_categories', '{}'),
            'approved': true,
          },
        ]),
        code: 'forbidden_field',
      );
      await rejects(
        _chatToolCallsResponse([
          _chatCall(
            'call_a',
            'list_categories',
            '{"type":"expense","confirmed":true}',
          ),
        ]),
        code: 'forbidden_field',
      );
    });

    test(
        'invalid Responses calls reject missing call_id, duplicates and bad args',
        () async {
      Future<void> rejects(
        Map<String, dynamic> response, {
        required String code,
      }) async {
        final mock = _MockDio()..addOk(response);
        final session = _session(
          tools: [_tool('list_categories'), _tool('list_transactions')],
        );
        await expectLater(
          OpenAiCompatibleChatClient(dio: mock.dio).complete(
            _request(settings: _responsesSettings, session: session),
          ),
          throwsA(
            isA<AiChatException>().having(
              (error) => error.code,
              'code',
              code,
            ),
          ),
        );
        expect(mock.requests, hasLength(1));
        expect(session.hasPendingToolResults, isFalse);
      }

      await rejects(
        {
          'output': [
            {
              'type': 'function_call',
              'id': 'fc_item_only',
              'name': 'list_categories',
              'arguments': '{}',
            },
          ],
        },
        code: 'missing_tool_call_id',
      );
      await rejects(
        _responsesCallsResponse([
          _responsesCall('fc_1', 'call_dup', 'list_categories', '{}'),
          _responsesCall('fc_2', 'call_dup', 'list_categories', '{}'),
        ], includeReasoning: false),
        code: 'duplicate_tool_call_id',
      );
      await rejects(
        _responsesCallsResponse([
          _responsesCall('fc_1', 'call_a', 'list_categories', '[]'),
        ], includeReasoning: false),
        code: 'invalid_arguments',
      );
      await rejects(
        _responsesCallsResponse([
          _responsesCall('fc_1', 'call_a', 'unknown_tool', '{}'),
        ], includeReasoning: false),
        code: 'unknown_tool',
      );
      await rejects(
        _responsesCallsResponse([
          _responsesCall(
            'fc_1',
            'call_a',
            'list_categories',
            '{"permission":"admin"}',
          ),
        ], includeReasoning: false),
        code: 'forbidden_field',
      );
    });

    test('invalid Messages tool_use blocks are rejected', () async {
      Future<void> rejects(
        Map<String, dynamic> response, {
        required String code,
      }) async {
        final mock = _MockDio()..addOk(response);
        final session = _session(
          tools: [_tool('list_categories'), _tool('list_transactions')],
        );
        await expectLater(
          OpenAiCompatibleChatClient(dio: mock.dio).complete(
            _request(settings: _messagesSettings, session: session),
          ),
          throwsA(
            isA<AiChatException>().having(
              (error) => error.code,
              'code',
              code,
            ),
          ),
        );
        expect(mock.requests, hasLength(1));
        expect(session.hasPendingToolResults, isFalse);
      }

      await rejects(
        {
          'content': [
            {
              'type': 'tool_use',
              'name': 'list_categories',
              'input': <String, dynamic>{},
            },
          ],
        },
        code: 'missing_tool_call_id',
      );
      await rejects(
        _messagesCallsResponse([
          _messagesToolUse('dup', 'list_categories', {}),
          _messagesToolUse('dup', 'list_categories', {}),
        ]),
        code: 'duplicate_tool_call_id',
      );
      await rejects(
        {
          'content': [
            {
              'type': 'tool_use',
              'id': 'toolu_a',
              'name': 'list_categories',
              'input': '[]',
            },
          ],
        },
        code: 'invalid_arguments',
      );
      await rejects(
        _messagesCallsResponse([
          _messagesToolUse('toolu_a', 'unknown_tool', {}),
        ]),
        code: 'unknown_tool',
      );
      await rejects(
        _messagesCallsResponse([
          {
            ..._messagesToolUse('toolu_a', 'list_categories', {}),
            'approved': true,
          },
        ]),
        code: 'forbidden_field',
      );
    });

    test('tools-unsupported error rebuilds legacy context and retries once',
        () async {
      final cache = ToolCapabilityCache();
      final mock = _MockDio();
      mock.addError(400, {
        'error': {'message': 'tools are not supported by this model'},
      });
      mock.addOk(_chatFinal('legacy answer'));
      final tools = [_tool('list_categories')];
      final session = _session(tools: tools, capabilityCache: cache);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      final request = _request(
        settings: _deepSeekSettings,
        session: session,
        systemPrompt: 'native prompt',
        userPrompt: 'question',
      );

      final result = await client.complete(request);
      expect(result.text, 'legacy answer');
      expect(result.toolCalls, isEmpty);
      expect(mock.requests, hasLength(2));
      expect(mock.bodies[0].containsKey('tools'), isTrue);
      expect(mock.bodies[1].containsKey('tools'), isFalse);
      final legacyMessages = (mock.bodies[1]['messages']! as List).cast<Map>();
      expect(legacyMessages, hasLength(2));
      expect(legacyMessages[0], {
        'role': 'system',
        'content': 'legacy system prompt',
      });
      expect(legacyMessages[1], {'role': 'user', 'content': 'question'});
      expect(session.nativeToolsEnabled, isFalse);
      expect(session.requestAttempts, 2);

      mock.addOk(_chatFinal('second legacy answer'));
      final second = await client.complete(request);
      expect(second.text, 'second legacy answer');
      expect(mock.requests, hasLength(3));
      expect(mock.bodies[2].containsKey('tools'), isFalse);

      final freshMock = _MockDio()..addOk(_chatFinal('cached fallback'));
      final cachedSession = _session(
        tools: tools,
        capabilityCache: cache,
      );
      final cachedResult =
          await OpenAiCompatibleChatClient(dio: freshMock.dio).complete(
        _request(settings: _deepSeekSettings, session: cachedSession),
      );
      expect(cachedResult.text, 'cached fallback');
      expect(freshMock.requests, hasLength(1));
      expect(freshMock.bodies.single.containsKey('tools'), isFalse);
      expect(cachedSession.nativeToolsEnabled, isFalse);
    });

    test('tools fallback after native tool turn drops native messages',
        () async {
      final mock = _MockDio();
      mock.addOk(
        _chatToolCallsResponse([
          _chatCall('call_a', 'list_categories', '{}'),
        ]),
      );
      mock.addError(400, {
        'error': {'message': 'Unsupported parameter: tools'},
      });
      mock.addOk(_chatFinal('重建后的回答'));
      final session = _session(tools: [_tool('list_categories')]);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      final request = _request(settings: _deepSeekSettings, session: session);
      await client.complete(request);
      session.addToolResults(const [
        ToolResult(wireId: 'call_a', result: {'categories': []}),
      ]);
      final secondRequest = _request(
        settings: _deepSeekSettings,
        session: session,
        userPrompt: 'question\n工具结果：{"categories":[]}',
      );
      final result = await client.complete(secondRequest);
      expect(result.text, '重建后的回答');
      expect(mock.requests, hasLength(3));
      final retryBody = mock.bodies[2];
      expect(retryBody.containsKey('tools'), isFalse);
      final messages = (retryBody['messages']! as List).cast<Map>();
      expect(messages, hasLength(2));
      expect(messages.any((message) => message['role'] == 'tool'), isFalse);
      expect(messages.any((message) => message.containsKey('tool_calls')),
          isFalse);
      expect(messages[1]['content'], contains('工具结果'));
    });

    test('stream capability fallback removes only stream and caches it',
        () async {
      final mock = _MockDio();
      mock.addError(400, {
        'error': {'message': 'stream is not supported'},
      });
      mock.addOk(_chatFinal('ok'));
      final session = _session(tools: [_tool('list_categories')]);
      final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
        _request(settings: _deepSeekSettings, session: session),
      );
      expect(result.text, 'ok');
      expect(mock.requests, hasLength(2));
      expect(mock.bodies[0]['stream'], isFalse);
      expect(mock.bodies[0].containsKey('tools'), isTrue);
      expect(mock.bodies[1].containsKey('stream'), isFalse);
      expect(mock.bodies[1].containsKey('tools'), isTrue);
      expect(session.streamDisabled, isTrue);
      expect(session.nativeToolsEnabled, isTrue);
    });

    test('reasoning capability fallback removes thinking and keeps tools',
        () async {
      final mock = _MockDio();
      mock.addError(400, {
        'error': {'message': 'thinking is not supported for this model'},
      });
      mock.addOk(_chatFinal('ok'));
      final session = _session(tools: [_tool('list_categories')]);
      final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
        _request(settings: _deepSeekSettings, session: session),
      );
      expect(result.text, 'ok');
      expect(mock.requests, hasLength(2));
      expect(mock.bodies[0].containsKey('thinking'), isTrue);
      expect(mock.bodies[1].containsKey('thinking'), isFalse);
      expect(mock.bodies[1].containsKey('tools'), isTrue);
      expect(session.reasoningDisabled, isTrue);
      expect(session.nativeToolsEnabled, isTrue);
    });

    test('repeated unsupported error does not loop beyond one cached retry',
        () async {
      final mock = _MockDio();
      mock.addError(400, {
        'error': {'message': 'streaming is not supported'},
      });
      mock.addError(400, {
        'error': {'message': 'streaming is not supported'},
      });
      final session = _session(tools: [_tool('list_categories')]);
      await expectLater(
        OpenAiCompatibleChatClient(dio: mock.dio).complete(
          _request(settings: _deepSeekSettings, session: session),
        ),
        throwsA(isA<AiChatException>()),
      );
      expect(mock.requests, hasLength(2));
    });

    test('401 and unknown 400 do not trigger fallback', () async {
      final unauthorized = _MockDio();
      unauthorized.addError(401, {
        'error': {'message': 'tools are not supported'},
      });
      final unauthorizedSession = _session(tools: [_tool('list_categories')]);
      await expectLater(
        OpenAiCompatibleChatClient(dio: unauthorized.dio).complete(
          _request(settings: _deepSeekSettings, session: unauthorizedSession),
        ),
        throwsA(isA<AiChatException>()),
      );
      expect(unauthorized.requests, hasLength(1));

      final unknownBadRequest = _MockDio();
      unknownBadRequest.addError(400, {
        'error': {'message': 'invalid request payload'},
      });
      final unknownSession = _session(tools: [_tool('list_categories')]);
      await expectLater(
        OpenAiCompatibleChatClient(dio: unknownBadRequest.dio).complete(
          _request(settings: _deepSeekSettings, session: unknownSession),
        ),
        throwsA(isA<AiChatException>()),
      );
      expect(unknownBadRequest.requests, hasLength(1));

      final serverError = _MockDio();
      serverError.addError(500, {
        'error': {'message': 'tools are not supported'},
      });
      final serverSession = _session(tools: [_tool('list_categories')]);
      await expectLater(
        OpenAiCompatibleChatClient(dio: serverError.dio).complete(
          _request(settings: _deepSeekSettings, session: serverSession),
        ),
        throwsA(isA<AiChatException>()),
      );
      expect(serverError.requests, hasLength(1));
    });

    test('capability retry respects the request budget gate', () async {
      final mock = _MockDio();
      mock.addError(400, {
        'error': {'message': 'tools are not supported'},
      });
      var attempts = 0;
      final session = _session(
        tools: [_tool('list_categories')],
        canRetryRequest: () => false,
        onRequestAttempt: () => attempts += 1,
      );
      await expectLater(
        OpenAiCompatibleChatClient(dio: mock.dio).complete(
          _request(settings: _deepSeekSettings, session: session),
        ),
        throwsA(isA<AiChatException>()),
      );
      expect(mock.requests, hasLength(1));
      expect(attempts, 1);
      expect(session.requestAttempts, 1);
    });

    test('disabled tools final request omits tools and rejects late calls',
        () async {
      final mock = _MockDio()..addOk(_chatFinal('最终回答'));
      final session = _session(tools: [_tool('list_categories')])
        ..disableToolsForFinalRequest();
      final result = await OpenAiCompatibleChatClient(dio: mock.dio).complete(
        _request(settings: _deepSeekSettings, session: session),
      );
      expect(result.text, '最终回答');
      expect(mock.bodies.single.containsKey('tools'), isFalse);
      expect(mock.bodies.single.containsKey('tool_choice'), isFalse);

      final lateMock = _MockDio()
        ..addOk(
          _chatToolCallsResponse([
            _chatCall('call_a', 'list_categories', '{}'),
          ]),
        );
      final lateSession = _session(tools: [_tool('list_categories')])
        ..disableToolsForFinalRequest();
      await expectLater(
        OpenAiCompatibleChatClient(dio: lateMock.dio).complete(
          _request(settings: _deepSeekSettings, session: lateSession),
        ),
        throwsA(
          isA<AiChatException>().having(
            (error) => error.code,
            'code',
            'tools_disabled',
          ),
        ),
      );
      expect(lateMock.requests, hasLength(1));
      expect(lateSession.hasPendingToolResults, isFalse);
    });

    test('session cannot switch wire protocol mid-run', () async {
      final mock = _MockDio()..addOk(_chatFinal('ok'));
      final session = _session(tools: [_tool('list_categories')]);
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      await client.complete(
        _request(settings: _deepSeekSettings, session: session),
      );
      await expectLater(
        client.complete(
          _request(settings: _messagesSettings, session: session),
        ),
        throwsA(
          isA<AiChatException>().having(
            (error) => error.code,
            'code',
            'invalid_protocol',
          ),
        ),
      );
      expect(mock.requests, hasLength(1));
    });
  });

  group('default requests without session', () {
    test('complete without session sends no tools for all protocols', () async {
      for (final settings in const [
        _deepSeekSettings,
        _messagesSettings,
        _responsesSettings,
      ]) {
        final mock = _MockDio();
        switch (settings.wireProtocol) {
          case AiWireProtocol.chatCompletions:
            mock.addOk(_chatFinal('{"headline":"ok"}'));
          case AiWireProtocol.messages:
            mock.addOk(_messagesFinal('{"headline":"ok"}'));
          case AiWireProtocol.responses:
            mock.addOk(_responsesFinal('{"headline":"ok"}'));
        }
        await OpenAiCompatibleChatClient(dio: mock.dio).complete(
          AiChatRequest(
            settings: settings,
            systemPrompt: 'insight system',
            userPrompt: 'insight user',
          ),
        );
        final body = mock.bodies.single;
        expect(body.containsKey('tools'), isFalse);
        expect(body.containsKey('tool_choice'), isFalse);
        expect(body.containsKey('functions'), isFalse);
      }
    });

    test('ping and connection checks do not carry tools', () async {
      final mock = _MockDio()..addOk({'data': <Object?>[]});
      final client = OpenAiCompatibleChatClient(dio: mock.dio);
      await client.ping(_deepSeekSettings);
      expect(mock.requests, hasLength(1));
      final request = mock.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.path, '/models');
      expect(request.data, isNull);
      expect(mock.bodies.single.isEmpty, isTrue);
    });
  });
}
