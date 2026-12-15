import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/database.dart';
import 'chat_models.dart';

class ChatRepository {
  ChatRepository(
    this._db, {
    String Function()? idGenerator,
    DateTime Function()? clock,
  })  : _newId = idGenerator ?? (() => const Uuid().v4()),
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final String Function() _newId;
  final DateTime Function() _clock;

  Future<ChatConversation> createConversation({
    required String bookId,
    String? title,
  }) async {
    final now = _clock().toUtc();
    final conversation = ChatConversation(
      id: _newId(),
      bookId: bookId,
      title: _normalizeTitle(title),
      createdAt: now,
      updatedAt: now,
    );
    await _db.customStatement(
      '''
INSERT INTO ai_conversations
  (id, book_id, title, created_at, updated_at, archived_at)
VALUES (?, ?, ?, ?, ?, NULL)
''',
      [
        conversation.id,
        conversation.bookId,
        conversation.title,
        conversation.createdAt.millisecondsSinceEpoch,
        conversation.updatedAt.millisecondsSinceEpoch,
      ],
    );
    return conversation;
  }

  Future<ChatConversation?> conversation(
    String id, {
    required String bookId,
  }) async {
    final row = await _db.customSelect(
      '''
SELECT * FROM ai_conversations
WHERE id = ? AND book_id = ? AND archived_at IS NULL
''',
      variables: [Variable<String>(id), Variable<String>(bookId)],
      readsFrom: {},
    ).getSingleOrNull();
    return row == null ? null : _conversationFromRow(row);
  }

  Future<List<ChatConversation>> listConversations(
    String bookId, {
    bool includeArchived = false,
  }) async {
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_conversations
WHERE book_id = ? ${includeArchived ? '' : 'AND archived_at IS NULL'}
ORDER BY updated_at DESC, rowid DESC
''',
      variables: [Variable<String>(bookId)],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _conversationFromRow(row)];
  }

  Future<List<ChatMessage>> messages(String conversationId) async {
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_messages
WHERE conversation_id = ?
ORDER BY created_at ASC, rowid ASC
''',
      variables: [Variable<String>(conversationId)],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _messageFromRow(row)];
  }

  Future<ChatMessage> appendMessage({
    required String conversationId,
    required ChatMessageRole role,
    required String content,
    String? structuredJson,
    String? model,
    int? promptTokens,
    int? completionTokens,
  }) async {
    final now = _clock().toUtc();
    final message = ChatMessage(
      id: _newId(),
      conversationId: conversationId,
      role: role,
      content: content,
      structuredJson: structuredJson,
      model: model,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      createdAt: now,
    );
    await _db.transaction(() async {
      await _db.customStatement(
        '''
INSERT INTO ai_messages
  (id, conversation_id, role, content, structured_json, model,
   prompt_tokens, completion_tokens, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
        [
          message.id,
          message.conversationId,
          message.role.name,
          message.content,
          message.structuredJson,
          message.model,
          message.promptTokens,
          message.completionTokens,
          message.createdAt.millisecondsSinceEpoch,
        ],
      );
      await _db.customStatement(
        'UPDATE ai_conversations SET updated_at = ? WHERE id = ?',
        [now.millisecondsSinceEpoch, conversationId],
      );
    });
    return message;
  }

  Future<void> updateTitle({
    required String conversationId,
    required String title,
  }) {
    return _db.customStatement(
      'UPDATE ai_conversations SET title = ?, updated_at = ? WHERE id = ?',
      [
        _normalizeTitle(title),
        _clock().toUtc().millisecondsSinceEpoch,
        conversationId,
      ],
    );
  }

  Future<void> archiveConversation({
    required String conversationId,
    required String bookId,
  }) {
    final now = _clock().toUtc().millisecondsSinceEpoch;
    return _db.customStatement(
      '''
UPDATE ai_conversations
SET archived_at = ?, updated_at = ?
WHERE id = ? AND book_id = ?
''',
      [now, now, conversationId, bookId],
    );
  }

  Future<void> deleteConversation({
    required String conversationId,
    required String bookId,
  }) async {
    await _db.transaction(() async {
      final owned = await _db.customSelect(
        'SELECT 1 FROM ai_conversations WHERE id = ? AND book_id = ?',
        variables: [
          Variable<String>(conversationId),
          Variable<String>(bookId),
        ],
        readsFrom: {},
      ).getSingleOrNull();
      if (owned == null) return;
      await _db.customStatement(
        'DELETE FROM ai_action_plans WHERE conversation_id = ?',
        [conversationId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_tool_observations
WHERE run_id IN (
  SELECT id FROM ai_agent_runs WHERE conversation_id = ?
)
''',
        [conversationId],
      );
      await _db.customStatement(
        'DELETE FROM ai_agent_runs WHERE conversation_id = ?',
        [conversationId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_memory_events
WHERE memory_id IN (
  SELECT id FROM ai_memories
  WHERE scope = 'conversation' AND source_conversation_id = ?
)
''',
        [conversationId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_memories
WHERE scope = 'conversation' AND source_conversation_id = ?
''',
        [conversationId],
      );
      await _db.customStatement(
        'DELETE FROM ai_messages WHERE conversation_id = ?',
        [conversationId],
      );
      await _db.customStatement(
        'DELETE FROM ai_conversations WHERE id = ? AND book_id = ?',
        [conversationId, bookId],
      );
    });
  }

  Future<void> clearBook(String bookId) async {
    await _db.transaction(() async {
      await _db.customStatement(
        '''
DELETE FROM ai_action_plans
WHERE book_id = ?
''',
        [bookId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_tool_observations
WHERE run_id IN (
  SELECT id FROM ai_agent_runs WHERE book_id = ?
)
''',
        [bookId],
      );
      await _db.customStatement(
        'DELETE FROM ai_agent_runs WHERE book_id = ?',
        [bookId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_memory_events
WHERE memory_id IN (
  SELECT id FROM ai_memories
  WHERE scope = 'conversation' AND source_conversation_id IN
    (SELECT id FROM ai_conversations WHERE book_id = ?)
)
''',
        [bookId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_memories
WHERE scope = 'conversation' AND source_conversation_id IN
  (SELECT id FROM ai_conversations WHERE book_id = ?)
''',
        [bookId],
      );
      await _db.customStatement(
        '''
DELETE FROM ai_messages
WHERE conversation_id IN (
  SELECT id FROM ai_conversations WHERE book_id = ?
)
''',
        [bookId],
      );
      await _db.customStatement(
        'DELETE FROM ai_conversations WHERE book_id = ?',
        [bookId],
      );
    });
  }

  ChatConversation _conversationFromRow(QueryRow row) {
    return ChatConversation(
      id: row.read<String>('id'),
      bookId: row.read<String>('book_id'),
      title: row.read<String>('title'),
      createdAt: _fromEpoch(row.read<int>('created_at')),
      updatedAt: _fromEpoch(row.read<int>('updated_at')),
      archivedAt: row.readNullable<int>('archived_at') == null
          ? null
          : _fromEpoch(row.read<int>('archived_at')),
    );
  }

  ChatMessage _messageFromRow(QueryRow row) {
    return ChatMessage(
      id: row.read<String>('id'),
      conversationId: row.read<String>('conversation_id'),
      role: ChatMessageRole.fromStorage(row.read<String>('role')),
      content: row.read<String>('content'),
      structuredJson: row.readNullable<String>('structured_json'),
      model: row.readNullable<String>('model'),
      promptTokens: row.readNullable<int>('prompt_tokens'),
      completionTokens: row.readNullable<int>('completion_tokens'),
      createdAt: _fromEpoch(row.read<int>('created_at')),
    );
  }

  static DateTime _fromEpoch(int value) =>
      DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);

  static String _normalizeTitle(String? value) {
    final text = (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '新对话';
    return text.length <= 30 ? text : '${text.substring(0, 30)}…';
  }
}
