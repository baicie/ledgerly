import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_memory.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/chat_context_builder.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  test('fast context budget compresses history and results without leaking ids',
      () {
    DateTime clock() => DateTime(2026, 12, 13, 10);
    final sentinelToken = 'sk-context-secret-1234567890';
    final sentinelPath = '/Users/private/ledger/secret.sqlite';
    final sentinelLongNumber = '6222021234567890123';
    final history = <ChatMessage>[];
    history.add(
      ChatMessage(
        id: 'msg-user-selection',
        conversationId: 'chat-0',
        role: ChatMessageRole.user,
        content: '使用 candidate-keep-1 继续刚才的修改请求',
        createdAt: clock(),
      ),
    );
    history.add(
      ChatMessage(
        id: 'msg-old-tool',
        conversationId: 'chat-0',
        role: ChatMessageRole.tool,
        content: jsonEncode({
          'tool': 'list_transactions',
          'arguments': {'keyword': '旧查询', 'account_id': 'ACCOUNT-SECRET-OLD'},
          'result': {
            'matched_count': 7,
            'listed_count': 7,
            'total': '321.00',
            'transactions': [
              {
                'transaction_id': 'TX-SECRET-OLD',
                'account_id': 'ACCOUNT-SECRET-OLD',
                'date': '2026-12-01',
                'amount': '321.00',
                'note': '旧工具笔记 $sentinelToken $sentinelPath',
              },
            ],
            'file_path': sentinelPath,
          },
        }),
        createdAt: clock(),
      ),
    );
    for (var index = 0; index < 98; index++) {
      history.add(
        ChatMessage(
          id: 'msg-$index',
          conversationId: 'chat-0',
          role: index.isEven ? ChatMessageRole.user : ChatMessageRole.assistant,
          content: '历史对话 $index ${'重复背景 ' * 8} $sentinelPath',
          createdAt: clock(),
        ),
      );
    }

    final observations = <ChatToolObservation>[];
    for (var index = 0; index < 11; index++) {
      observations.add(
        ChatToolObservation(
          tool: 'list_transactions',
          arguments: {'keyword': 'filter-$index', 'limit': 50},
          result: {
            'matched_count': 40,
            'listed_count': 40,
            'truncated': false,
            'total': '${100 + index}.00',
            'transactions': [
              for (var row = 0; row < 40; row++)
                {
                  'transaction_id': 'TX-SECRET-$index-$row',
                  'account_id': 'ACCOUNT-SECRET-$index-$row',
                  'date': '2026-12-${(row % 28) + 1}',
                  'amount': '${row + 1}.00',
                  'note': '第 $row 行 $sentinelLongNumber $sentinelToken',
                },
            ],
          },
        ),
      );
    }
    observations.add(
      ChatToolObservation(
        tool: 'get_period_summary',
        arguments: {'keyword': 'filter-latest', 'from': '2026-12-01'},
        result: {
          'matched_count': 12,
          'total': '999.99',
          'expense_by_category': {
            '餐饮': '88.00',
            'account_internal_id': 'DROP-ME-ID',
            '/Users/private/category': '1.00',
          },
          'by_month': {
            '2026-12': {'income': '10.00', 'expense': '20.00'},
          },
          'attachments': [
            {
              'file_name': sentinelPath,
              'mime': 'application/pdf',
              'upload_status': 'uploaded',
              'file_path': sentinelPath,
            },
          ],
          'error': '最新错误 $sentinelToken $sentinelPath',
        },
      ),
    );

    final memory = AiMemory(
      id: 'memory-secret-id',
      scope: AiMemoryScope.book,
      bookId: defaultBookId,
      kind: AiMemoryKind.writingPreference,
      key: 'secret_context_key',
      value: const {'text': 'safe'},
      displayText: '记忆 $sentinelToken $sentinelPath',
      status: AiMemoryStatus.active,
      confidence: 0.9,
      sourceConversationId: 'chat-0',
      createdAt: clock(),
      updatedAt: clock(),
      revision: 0,
    );
    final pageContext = ChatPageContext(
      source: ChatEntrySource.insight,
      insightKind: 'monthly',
      insightHeadline: '摘要 $sentinelToken',
      insightHighlights: ['亮点 $sentinelPath'],
      insightAdvice: ['建议 $sentinelLongNumber'],
    );

    final builder = ChatContextBuilder(clock: clock);
    final prompt = builder.buildUserPrompt(
      question: '帮我看看这个月花了多少？',
      pageContext: pageContext,
      history: history,
      observations: observations,
      memories: [memory],
      reasoningLevel: AiReasoningLevel.fast,
      remainingToolRounds: 2,
    );

    final bytes = utf8.encode(prompt).length;
    expect(bytes, lessThanOrEqualTo(12 * 1024));
    expect(prompt, isNot(contains('TX-SECRET')));
    expect(prompt, isNot(contains('ACCOUNT-SECRET')));
    expect(prompt, isNot(contains('transaction_id')));
    expect(prompt, isNot(contains('account_id')));
    expect(prompt, isNot(contains(sentinelToken)));
    expect(prompt, isNot(contains(sentinelPath)));
    expect(prompt, isNot(contains(sentinelLongNumber)));
    expect(prompt, isNot(contains('DROP-ME-ID')));
    expect(prompt, isNot(contains('memory-secret-id')));

    expect(prompt, contains('帮我看看这个月花了多少？'));
    expect(prompt, contains('candidate-keep-1'));
    expect(prompt, contains('999.99'));
    expect(prompt, contains('filter-latest'));
    expect(prompt, contains('餐饮'));
    expect(prompt, contains('88.00'));
    expect(prompt, contains('2026-12'));
    expect(prompt, contains('最新错误'));
    expect(prompt, contains('"truncated": true'));
    expect(prompt, contains('"context_truncated": true'));

    final jsonStart = prompt.indexOf('{');
    final payload =
        jsonDecode(prompt.substring(jsonStart)) as Map<String, dynamic>;
    final toolResults = payload['tool_results'] as List<dynamic>;
    expect(toolResults, isNotEmpty);
    for (final entry in toolResults) {
      final map = entry as Map<String, dynamic>;
      expect(map.containsKey('tool'), isTrue);
      expect(map.containsKey('arguments'), isTrue);
      expect(map.containsKey('result'), isTrue);
      expect(map['result'], isA<Map<String, dynamic>>());
    }
    expect(payload['latest_error'], isNotNull);
    expect(payload['latest_error'].toString(), contains('最新错误'));

    final second = builder.buildUserPrompt(
      question: '帮我看看这个月花了多少？',
      pageContext: pageContext,
      history: history,
      observations: observations,
      memories: [memory],
      reasoningLevel: AiReasoningLevel.fast,
      remainingToolRounds: 2,
    );
    expect(second, prompt);
  });

  test('long current question is never truncated and keeps denial tail', () {
    final question = '${'账' * 3800}不要修改';
    final prompt = ChatContextBuilder(
      clock: () => DateTime(2026, 12, 13, 10),
    ).buildUserPrompt(
      question: question,
      history: [
        for (var index = 0; index < 30; index++)
          ChatMessage(
            id: 'long-q-history-$index',
            conversationId: 'chat-0',
            role:
                index.isEven ? ChatMessageRole.user : ChatMessageRole.assistant,
            content: '历史消息 $index ${'背景 ' * 20}',
            createdAt: DateTime(2026, 12, 13, 10),
          ),
      ],
      observations: [
        ChatToolObservation(
          tool: 'list_transactions',
          arguments: const {'keyword': '长问题'},
          result: {
            'matched_count': 1,
            'total': '12.00',
            'transactions': [
              {
                'transaction_id': 'TX-LONG-QUESTION',
                'date': '2026-12-01',
                'amount': '12.00',
              },
            ],
          },
        ),
      ],
      reasoningLevel: AiReasoningLevel.fast,
    );
    expect(prompt, contains(question));
    expect(prompt, contains('不要修改'));
    expect(prompt, isNot(contains('TX-LONG-QUESTION')));
    final jsonStart = prompt.indexOf('{');
    final payload =
        jsonDecode(prompt.substring(jsonStart)) as Map<String, dynamic>;
    expect(payload['question'], question);
  });

  test('memory modes and conversations stay isolated for list and search',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger =
        LedgerRepository(db, deviceIdLoader: () async => 'memory-isolation');
    await ledger.seedIfEmpty();
    final store = AiMemoryStore(db);
    await store.remember(
      scope: AiMemoryScope.conversation,
      kind: AiMemoryKind.writingPreference,
      key: 'chat0_pref',
      value: const {'text': 'chat0'},
      displayText: 'CHAT0_STATEMENT',
      sourceConversationId: 'chat-0',
      bookId: defaultBookId,
    );
    await store.remember(
      scope: AiMemoryScope.conversation,
      kind: AiMemoryKind.writingPreference,
      key: 'chat1_pref',
      value: const {'text': 'chat1'},
      displayText: 'CHAT1_STATEMENT',
      sourceConversationId: 'chat-1',
      bookId: defaultBookId,
    );
    await store.remember(
      scope: AiMemoryScope.book,
      kind: AiMemoryKind.writingPreference,
      key: 'book_pref',
      value: const {'text': 'book'},
      displayText: 'BOOK_STATEMENT',
      sourceConversationId: 'chat-0',
      bookId: defaultBookId,
    );
    await store.remember(
      scope: AiMemoryScope.user,
      kind: AiMemoryKind.writingPreference,
      key: 'user_pref',
      value: const {'text': 'user'},
      displayText: 'USER_STATEMENT',
      sourceConversationId: 'chat-0',
    );

    ChatToolRegistry registryFor(AiMemoryMode mode) => ChatToolRegistry(
          ledgerRepository: ledger,
          budgetRepository: LocalBudgetRepository(db),
          recurringRepository: LocalRecurringRepository(db),
          bookId: defaultBookId,
          memoryStore: store,
          memoryMode: mode,
        );

    Future<String> combined(AiMemoryMode mode, String conversationId) async {
      final registry = registryFor(mode);
      final listed = await registry.execute(
        'memory_list',
        const {},
        conversationId: conversationId,
      );
      final searched = await registry.execute(
        'memory_search',
        const {},
        conversationId: conversationId,
      );
      return '${listed.observation.result}|${searched.observation.result}';
    }

    final off = await combined(AiMemoryMode.off, 'chat-0');
    expect(off, isNot(contains('CHAT0_STATEMENT')));
    expect(off, isNot(contains('CHAT1_STATEMENT')));
    expect(off, isNot(contains('BOOK_STATEMENT')));
    expect(off, isNot(contains('USER_STATEMENT')));

    final conversation0 = await combined(AiMemoryMode.conversation, 'chat-0');
    expect(conversation0, contains('CHAT0_STATEMENT'));
    expect(conversation0, isNot(contains('CHAT1_STATEMENT')));
    expect(conversation0, isNot(contains('BOOK_STATEMENT')));
    expect(conversation0, isNot(contains('USER_STATEMENT')));

    final conversation1 = await combined(AiMemoryMode.conversation, 'chat-1');
    expect(conversation1, contains('CHAT1_STATEMENT'));
    expect(conversation1, isNot(contains('CHAT0_STATEMENT')));

    final book = await combined(AiMemoryMode.book, 'chat-0');
    expect(book, contains('CHAT0_STATEMENT'));
    expect(book, contains('BOOK_STATEMENT'));
    expect(book, isNot(contains('CHAT1_STATEMENT')));
    expect(book, isNot(contains('USER_STATEMENT')));

    final allBooks = await combined(AiMemoryMode.allBooks, 'chat-0');
    expect(allBooks, contains('CHAT0_STATEMENT'));
    expect(allBooks, contains('BOOK_STATEMENT'));
    expect(allBooks, contains('USER_STATEMENT'));
    expect(allBooks, isNot(contains('CHAT1_STATEMENT')));
  });

  test('projection keeps safe dynamic aggregate keys and drops private data',
      () {
    final projected = ChatModelProjection.publicData({
      'expense_by_category': {
        '餐饮': '88.00',
        'transport_id': 'DROP-ID',
        'token_key': 'DROP-TOKEN',
      },
      'by_month': {
        '2026-12': {'income': '10.00', 'expense': '20.00'},
      },
      'nested': [
        {
          'transaction_id': 'DROP-NESTED-ID',
          'description': 'ok /Users/private/file sk-1234567890',
        },
      ],
    }) as Map<String, Object?>;
    final encoded = jsonEncode(projected);
    expect(encoded, contains('餐饮'));
    expect(encoded, contains('88.00'));
    expect(encoded, contains('2026-12'));
    expect(encoded, isNot(contains('DROP-ID')));
    expect(encoded, isNot(contains('DROP-TOKEN')));
    expect(encoded, isNot(contains('DROP-NESTED-ID')));
    expect(encoded, isNot(contains('/Users/private')));
    expect(encoded, isNot(contains('sk-1234567890')));
  });
}
