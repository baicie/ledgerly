import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_memory.dart';
import 'package:ledgerly_client/ai/agent/agent_run.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/turn_intent.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late AiMemoryStore store;
  late ChatRepository chats;
  var now = DateTime.utc(2026, 12, 13, 10);
  var sequence = 0;

  setUp(() async {
    now = DateTime.utc(2026, 12, 13, 10);
    sequence = 0;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = AiMemoryStore(
      db,
      idGenerator: () => 'memory-${++sequence}',
      clock: () => now,
    );
    chats = ChatRepository(
      db,
      idGenerator: () => 'conversation-${++sequence}',
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('candidate memories stay invisible until activated', () async {
    final candidate = await store.propose(
      scope: AiMemoryScope.book,
      kind: AiMemoryKind.categoryPreference,
      key: 'coffee_category',
      value: const {'category_name': '饮品'},
      displayText: '咖啡通常归到饮品',
      sourceConversationId: 'conversation-1',
      bookId: defaultBookId,
    );
    expect(candidate.status, AiMemoryStatus.candidate);
    expect(
      await store.search(
        bookId: defaultBookId,
        conversationId: 'conversation-1',
        mode: AiMemoryMode.book,
      ),
      isEmpty,
    );

    await store.activate(candidate.id);
    final visible = await store.search(
      bookId: defaultBookId,
      conversationId: 'conversation-1',
      mode: AiMemoryMode.book,
    );
    expect(visible, hasLength(1));
    expect(visible.single.displayText, '咖啡通常归到饮品');
    expect(visible.single.lastUsedAt, isNotNull);
    expect(await store.events(candidate.id), isNotEmpty);
  });

  test('memory modes isolate conversation, book and user scopes', () async {
    for (final entry in [
      (AiMemoryScope.conversation, 'conversation-a', defaultBookId),
      (AiMemoryScope.book, 'conversation-a', defaultBookId),
      (AiMemoryScope.user, 'conversation-a', null),
    ]) {
      await store.remember(
        scope: entry.$1,
        kind: AiMemoryKind.writingPreference,
        key: 'prefers_${entry.$1.name}',
        value: const {'language': 'zh'},
        displayText: '偏好 ${entry.$1.name}',
        sourceConversationId: entry.$2,
        bookId: entry.$3,
      );
    }

    final conversationOnly = await store.search(
      bookId: defaultBookId,
      conversationId: 'conversation-a',
      mode: AiMemoryMode.conversation,
    );
    expect(conversationOnly, hasLength(1));
    expect(conversationOnly.single.scope, AiMemoryScope.conversation);

    final book = await store.search(
      bookId: defaultBookId,
      conversationId: 'conversation-a',
      mode: AiMemoryMode.book,
    );
    expect(book, hasLength(2));
    expect(book.map((item) => item.scope), isNot(contains(AiMemoryScope.user)));

    final allBooks = await store.search(
      bookId: defaultBookId,
      conversationId: 'conversation-a',
      mode: AiMemoryMode.allBooks,
    );
    expect(allBooks, hasLength(3));

    final off = await store.search(
      bookId: defaultBookId,
      conversationId: 'conversation-a',
      mode: AiMemoryMode.off,
    );
    expect(off, isEmpty);
  });

  test('sensitive values are rejected before persistence', () async {
    await expectLater(
      store.propose(
        scope: AiMemoryScope.book,
        kind: AiMemoryKind.writingPreference,
        key: 'api_key_preference',
        value: const {'token': 'sk-super-secret-value'},
        displayText: '我的 key 是 sk-super-secret-value',
        sourceConversationId: 'conversation-1',
        bookId: defaultBookId,
      ),
      throwsA(isA<AiMemoryException>()),
    );
    expect(await store.list(bookId: defaultBookId), isEmpty);
  });

  test('expired memories stop being injected', () async {
    final memory = await store.remember(
      scope: AiMemoryScope.book,
      kind: AiMemoryKind.datePreference,
      key: 'yesterday_notification',
      value: const {'date': 'occurred_at'},
      displayText: '通知按发生日期记账',
      sourceConversationId: 'conversation-1',
      bookId: defaultBookId,
      expiresAt: now.add(const Duration(hours: 1)),
    );
    expect(memory.status, AiMemoryStatus.active);
    now = now.add(const Duration(hours: 2));
    await store.expireDue();
    expect(
      await store.search(
        bookId: defaultBookId,
        conversationId: 'conversation-1',
      ),
      isEmpty,
    );
    expect((await store.get(memory.id))!.status, AiMemoryStatus.expired);
  });

  test('clearing a book keeps user-scoped preferences', () async {
    await store.remember(
      scope: AiMemoryScope.book,
      kind: AiMemoryKind.accountAlias,
      key: 'salary_card',
      value: const {'account_name': '工资卡'},
      displayText: '工资卡是工资账户',
      sourceConversationId: 'conversation-1',
      bookId: defaultBookId,
    );
    await store.remember(
      scope: AiMemoryScope.user,
      kind: AiMemoryKind.writingPreference,
      key: 'language',
      value: const {'language': 'zh'},
      displayText: '用中文回答',
      sourceConversationId: 'conversation-1',
    );

    await store.clearBook(defaultBookId);
    final remaining = await store.list();
    expect(remaining, hasLength(1));
    expect(remaining.single.scope, AiMemoryScope.user);
  });

  test('deleting a conversation removes conversation-scoped memories',
      () async {
    final conversation = await chats.createConversation(
      bookId: defaultBookId,
      title: 'test',
    );
    await store.remember(
      scope: AiMemoryScope.conversation,
      kind: AiMemoryKind.conversationSummary,
      key: 'summary',
      value: const {'summary': '用户本月关注餐饮'},
      displayText: '用户本月关注餐饮',
      sourceConversationId: conversation.id,
      bookId: defaultBookId,
    );
    await chats.deleteConversation(
      conversationId: conversation.id,
      bookId: defaultBookId,
    );
    expect(await store.list(bookId: defaultBookId), isEmpty);
  });

  test('agent runs and observations are persisted locally', () async {
    final runs = AiAgentRunStore(
      db,
      idGenerator: () => 'run-${++sequence}',
      clock: () => now,
    );
    final run = await runs.start(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      userMessageId: 'message-1',
      reasoningLevel: AiReasoningLevel.deep,
      executionMode: AiChatExecutionMode.confirm.name,
      memoryMode: AiMemoryMode.book.name,
      intent: TurnIntentKind.write,
    );
    await runs.recordObservation(
      runId: run.id,
      observation: const ChatToolObservation(
        tool: 'list_transactions',
        arguments: {'limit': 5},
        result: {'count': 0},
      ),
    );
    await runs.complete(run.id, toolRounds: 1);
    final recent = await runs.recentRuns(bookId: defaultBookId);
    expect(recent, hasLength(1));
    expect(recent.single.status, 'completed');
    expect(recent.single.toolRounds, 1);
    expect(recent.single.reasoningLevel, AiReasoningLevel.deep);
  });
}
