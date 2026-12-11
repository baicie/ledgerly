import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/data/database.dart';

void main() {
  late AppDatabase db;
  late ChatRepository repository;
  var sequence = 0;

  setUp(() {
    sequence = 0;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = ChatRepository(
      db,
      idGenerator: () => 'id-${++sequence}',
      clock: () => DateTime.utc(2026, 12, 11, 8),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('stores conversations and messages locally by book', () async {
    final conversation = await repository.createConversation(
      bookId: 'book-a',
      title: '本月支出',
    );
    await repository.appendMessage(
      conversationId: conversation.id,
      role: ChatMessageRole.user,
      content: '这个月花了多少钱',
    );
    await repository.appendMessage(
      conversationId: conversation.id,
      role: ChatMessageRole.assistant,
      content: '本月支出为 38.00 元。',
      structuredJson: '{"sources":[]}',
      model: 'deepseek-v4-flash',
      promptTokens: 10,
      completionTokens: 8,
    );

    final messages = await repository.messages(conversation.id);
    expect(messages, hasLength(2));
    expect(messages.first.role, ChatMessageRole.user);
    expect(messages.last.model, 'deepseek-v4-flash');
    expect(await repository.conversation(conversation.id, bookId: 'book-b'),
        isNull);
    expect(await repository.listConversations('book-a'), hasLength(1));
    expect(await repository.listConversations('book-b'), isEmpty);
  });

  test('deletes one conversation and clears the current book only', () async {
    final first = await repository.createConversation(
      bookId: 'book-a',
      title: '一',
    );
    final second = await repository.createConversation(
      bookId: 'book-a',
      title: '二',
    );
    final other = await repository.createConversation(
      bookId: 'book-b',
      title: '三',
    );
    for (final conversation in [first, second, other]) {
      await repository.appendMessage(
        conversationId: conversation.id,
        role: ChatMessageRole.user,
        content: conversation.title,
      );
      await db.customStatement(
        '''
INSERT INTO ai_action_plans (
  id, conversation_id, book_id, action_type, status, summary, plan_json,
  base_snapshot_json, created_at, expires_at
) VALUES (?, ?, ?, 'update_transaction', 'awaitingConfirmation', 'test',
          '{}', '[]', 0, 1)
''',
        [
          'plan-${conversation.id}',
          conversation.id,
          conversation.bookId,
        ],
      );
    }

    await repository.deleteConversation(
      conversationId: first.id,
      bookId: 'book-a',
    );
    expect(await repository.messages(first.id), isEmpty);
    expect(await _planCount(db, first.id), 0);
    expect(await repository.listConversations('book-a'), hasLength(1));

    await repository.clearBook('book-a');
    expect(await repository.listConversations('book-a'), isEmpty);
    expect(await repository.messages(second.id), isEmpty);
    expect(await _planCount(db, second.id), 0);
    expect(await _planCount(db, other.id), 1);
    expect(await repository.listConversations('book-b'), hasLength(1));
    expect(await repository.messages(other.id), hasLength(1));
  });

  test('chat storage never creates pending ledger mutations', () async {
    final conversation = await repository.createConversation(
      bookId: 'book-a',
      title: '聊天',
    );
    await repository.appendMessage(
      conversationId: conversation.id,
      role: ChatMessageRole.assistant,
      content: '已查询本地数据。',
    );

    final pending = await db.select(db.pendingMutations).get();
    expect(pending, isEmpty);
  });
}

Future<int> _planCount(AppDatabase db, String conversationId) async {
  final row = await db.customSelect(
    'SELECT COUNT(*) AS count FROM ai_action_plans WHERE conversation_id = ?',
    variables: [
      Variable<String>(conversationId),
    ],
    readsFrom: {},
  ).getSingle();
  return row.read<int>('count');
}
