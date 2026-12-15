import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/database.dart';
import '../ai_models.dart';
import '../chat/chat_models.dart';

enum AiMemoryScope {
  conversation,
  book,
  user;

  static AiMemoryScope? tryParse(String? raw) {
    for (final scope in values) {
      if (scope.name == raw) return scope;
    }
    return null;
  }
}

enum AiMemoryKind {
  accountAlias,
  categoryPreference,
  merchantRule,
  datePreference,
  budgetPreference,
  writingPreference,
  safetyPreference,
  conversationSummary;

  static AiMemoryKind? tryParse(String? raw) {
    for (final kind in values) {
      if (kind.name == raw) return kind;
    }
    return null;
  }

  bool get isLowRiskPreference => switch (this) {
        accountAlias ||
        categoryPreference ||
        merchantRule ||
        datePreference ||
        budgetPreference ||
        writingPreference =>
          true,
        safetyPreference || conversationSummary => false,
      };
}

enum AiMemoryStatus {
  candidate,
  active,
  rejected,
  expired,
  revoked;

  static AiMemoryStatus tryParse(String? raw) {
    for (final status in values) {
      if (status.name == raw) return status;
    }
    return AiMemoryStatus.candidate;
  }
}

class AiMemory {
  const AiMemory({
    required this.id,
    required this.scope,
    required this.kind,
    required this.key,
    required this.value,
    required this.displayText,
    required this.status,
    required this.confidence,
    required this.sourceConversationId,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    this.bookId,
    this.expiresAt,
    this.lastUsedAt,
  });

  final String id;
  final AiMemoryScope scope;
  final String? bookId;
  final AiMemoryKind kind;
  final String key;
  final Map<String, Object?> value;
  final String displayText;
  final AiMemoryStatus status;
  final double confidence;
  final String sourceConversationId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? expiresAt;
  final DateTime? lastUsedAt;
  final int revision;

  bool get isActive => status == AiMemoryStatus.active;

  Map<String, Object?> toInjectionJson() {
    final projected = ChatModelProjection.publicData({
      'kind': kind.name,
      'statement': displayText,
      'confidence': confidence,
      'scope': scope.name,
    }, maxStringLength: AiMemorySafety.maxDisplayLength);
    if (projected is Map<String, Object?>) return projected;
    return const {};
  }
}

class AiMemoryEvent {
  const AiMemoryEvent({
    required this.id,
    required this.memoryId,
    required this.event,
    required this.actor,
    required this.createdAt,
    this.before,
    this.after,
  });

  final String id;
  final String memoryId;
  final String event;
  final String actor;
  final Map<String, Object?>? before;
  final Map<String, Object?>? after;
  final DateTime createdAt;
}

class AiMemoryException implements Exception {
  const AiMemoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Filters credentials and financial identifiers before anything reaches the
/// persistent memory table or the model context.
class AiMemorySafety {
  const AiMemorySafety();

  static const int maxKeyLength = 80;
  static const int maxDisplayLength = 240;
  static const int maxValueDepth = 4;

  static final RegExp _apiKey = RegExp(
    r'\b(?:sk-[A-Za-z0-9_-]{8,}|bearer\s+[A-Za-z0-9._-]{8,})\b',
    caseSensitive: false,
  );
  static final RegExp _longNumber = RegExp(r'\b\d{15,19}\b');
  static final RegExp _secretHint = RegExp(
    r'(api\s*key|apikey|access\s*token|password|passwd|secret|密码|令牌|密钥|'
    r'身份证|银行卡号|家庭住址|附件原文|图片内容)',
    caseSensitive: false,
  );
  static const Set<String> _forbiddenKeys = {
    'api_key',
    'apikey',
    'token',
    'password',
    'passwd',
    'secret',
    'card_number',
    'id_number',
    'address',
    'attachment_content',
    'ocr',
    'system_prompt',
  };

  static void validate({
    required String key,
    required String displayText,
    required Map<String, Object?> value,
  }) {
    final normalizedKey = key.trim().toLowerCase();
    if (normalizedKey.isEmpty || normalizedKey.length > maxKeyLength) {
      throw const AiMemoryException('记忆键为空或过长。');
    }
    if (_forbiddenKeys.contains(normalizedKey) ||
        _forbiddenKeys.any(normalizedKey.contains)) {
      throw const AiMemoryException('敏感字段不能保存为长期记忆。');
    }
    final text = displayText.trim();
    if (text.isEmpty || text.length > maxDisplayLength) {
      throw const AiMemoryException('记忆内容为空或过长。');
    }
    final encoded = jsonEncode(value);
    if (encoded.length > 2000) {
      throw const AiMemoryException('记忆值过长。');
    }
    if (_apiKey.hasMatch(text) ||
        _apiKey.hasMatch(encoded) ||
        _longNumber.hasMatch(text) ||
        _secretHint.hasMatch(text) ||
        _containsDeepValue(value)) {
      throw const AiMemoryException('记忆包含敏感信息，已拒绝保存。');
    }
  }

  static bool _containsDeepValue(Object? value, [int depth = 0]) {
    if (depth > maxValueDepth) return true;
    if (value is Map) {
      for (final entry in value.entries) {
        if (_secretHint.hasMatch(entry.key.toString())) return true;
        if (_containsDeepValue(entry.value, depth + 1)) return true;
      }
    }
    if (value is Iterable) {
      for (final item in value) {
        if (_containsDeepValue(item, depth + 1)) return true;
      }
    }
    if (value is String) {
      return _apiKey.hasMatch(value) ||
          _longNumber.hasMatch(value) ||
          _secretHint.hasMatch(value);
    }
    return false;
  }
}

class AiMemoryStore {
  AiMemoryStore(
    this._db, {
    String Function()? idGenerator,
    DateTime Function()? clock,
  })  : _newId = idGenerator ?? (() => const Uuid().v4()),
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final String Function() _newId;
  final DateTime Function() _clock;

  Future<AiMemory> propose({
    required AiMemoryScope scope,
    required AiMemoryKind kind,
    required String key,
    required Map<String, Object?> value,
    required String displayText,
    required String sourceConversationId,
    String? bookId,
    double confidence = 0.7,
    DateTime? expiresAt,
  }) {
    return _insert(
      scope: scope,
      kind: kind,
      key: key,
      value: value,
      displayText: displayText,
      sourceConversationId: sourceConversationId,
      bookId: bookId,
      confidence: confidence,
      status: AiMemoryStatus.candidate,
      expiresAt: expiresAt,
    );
  }

  Future<AiMemory> remember({
    required AiMemoryScope scope,
    required AiMemoryKind kind,
    required String key,
    required Map<String, Object?> value,
    required String displayText,
    required String sourceConversationId,
    String? bookId,
    double confidence = 0.95,
    DateTime? expiresAt,
  }) {
    return _insert(
      scope: scope,
      kind: kind,
      key: key,
      value: value,
      displayText: displayText,
      sourceConversationId: sourceConversationId,
      bookId: bookId,
      confidence: confidence,
      status: AiMemoryStatus.active,
      expiresAt: expiresAt,
    );
  }

  Future<AiMemory> _insert({
    required AiMemoryScope scope,
    required AiMemoryKind kind,
    required String key,
    required Map<String, Object?> value,
    required String displayText,
    required String sourceConversationId,
    required AiMemoryStatus status,
    required double confidence,
    String? bookId,
    DateTime? expiresAt,
  }) async {
    AiMemorySafety.validate(
      key: key,
      displayText: displayText,
      value: value,
    );
    if (sourceConversationId.trim().isEmpty) {
      throw const AiMemoryException('记忆缺少来源会话。');
    }
    if (scope == AiMemoryScope.book && (bookId == null || bookId.isEmpty)) {
      throw const AiMemoryException('账本记忆缺少账本。');
    }
    if (scope == AiMemoryScope.user) {
      bookId = null;
    }
    final now = _clock().toUtc();
    final memory = AiMemory(
      id: _newId(),
      scope: scope,
      bookId: bookId,
      kind: kind,
      key: key.trim(),
      value: Map.unmodifiable(value),
      displayText: displayText.trim(),
      status: status,
      confidence: confidence.clamp(0, 1).toDouble(),
      sourceConversationId: sourceConversationId,
      createdAt: now,
      updatedAt: now,
      expiresAt: expiresAt?.toUtc(),
      revision: 0,
    );
    await _db.transaction(() async {
      await _db.customStatement(
        '''
INSERT INTO ai_memories
  (id, scope, book_id, kind, key, value_json, display_text, status,
   confidence, source_conversation_id, created_at, updated_at, last_used_at,
   expires_at, revision)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?)
''',
        [
          memory.id,
          memory.scope.name,
          memory.bookId,
          memory.kind.name,
          memory.key,
          jsonEncode(memory.value),
          memory.displayText,
          memory.status.name,
          memory.confidence,
          memory.sourceConversationId,
          now.millisecondsSinceEpoch,
          now.millisecondsSinceEpoch,
          memory.expiresAt?.millisecondsSinceEpoch,
          memory.revision,
        ],
      );
      await _appendEvent(
        memoryId: memory.id,
        event: 'created',
        actor: 'agent',
        after: _memoryPayload(memory),
      );
    });
    return memory;
  }

  Future<List<AiMemory>> search({
    required String bookId,
    required String conversationId,
    AiMemoryMode mode = AiMemoryMode.book,
    int limit = 20,
  }) async {
    if (mode == AiMemoryMode.off) return const [];
    final now = _clock().toUtc().millisecondsSinceEpoch;
    final clauses = <String>[
      "status = 'active'",
      '(expires_at IS NULL OR expires_at > ?)',
    ];
    final variables = <Variable<Object>>[Variable<int>(now)];
    switch (mode) {
      case AiMemoryMode.off:
        return const [];
      case AiMemoryMode.conversation:
        clauses.add(
          "(scope = 'conversation' AND source_conversation_id = ?)",
        );
        variables.add(Variable<String>(conversationId));
        break;
      case AiMemoryMode.book:
        clauses.add(
          "((scope = 'conversation' AND source_conversation_id = ?) OR "
          "(scope = 'book' AND book_id = ?))",
        );
        variables
          ..add(Variable<String>(conversationId))
          ..add(Variable<String>(bookId));
        break;
      case AiMemoryMode.allBooks:
        clauses.add(
          "((scope = 'conversation' AND source_conversation_id = ?) OR "
          "(scope = 'book' AND book_id = ?) OR scope = 'user')",
        );
        variables
          ..add(Variable<String>(conversationId))
          ..add(Variable<String>(bookId));
        break;
    }
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_memories
WHERE ${clauses.join(' AND ')}
ORDER BY confidence DESC, updated_at DESC
LIMIT ?
''',
      variables: [...variables, Variable<int>(limit.clamp(1, 50).toInt())],
      readsFrom: {},
    ).get();
    final memories = [for (final row in rows) _memoryFromRow(row)];
    if (memories.isNotEmpty) {
      final ids = [for (final memory in memories) memory.id];
      final placeholders = List.filled(ids.length, '?').join(', ');
      await _db.customStatement(
        'UPDATE ai_memories SET last_used_at = ? WHERE id IN ($placeholders)',
        [now, ...ids],
      );
      final usedAt = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
      return [
        for (final memory in memories)
          AiMemory(
            id: memory.id,
            scope: memory.scope,
            bookId: memory.bookId,
            kind: memory.kind,
            key: memory.key,
            value: memory.value,
            displayText: memory.displayText,
            status: memory.status,
            confidence: memory.confidence,
            sourceConversationId: memory.sourceConversationId,
            createdAt: memory.createdAt,
            updatedAt: memory.updatedAt,
            expiresAt: memory.expiresAt,
            lastUsedAt: usedAt,
            revision: memory.revision,
          ),
      ];
    }
    return memories;
  }

  Future<List<AiMemory>> list({
    String? bookId,
    String? conversationId,
    AiMemoryMode? mode,
    AiMemoryScope? scope,
    AiMemoryStatus? status,
    int limit = 100,
  }) async {
    if (mode == AiMemoryMode.off) return const [];
    final clauses = <String>['1 = 1'];
    final variables = <Variable<Object>>[];
    if (mode != null) {
      switch (mode) {
        case AiMemoryMode.off:
          return const [];
        case AiMemoryMode.conversation:
          clauses.add(
            "(scope = 'conversation' AND source_conversation_id = ?)",
          );
          variables.add(Variable<String>(conversationId ?? ''));
          break;
        case AiMemoryMode.book:
          clauses.add(
            "((scope = 'conversation' AND source_conversation_id = ?) OR "
            "(scope = 'book' AND book_id = ?))",
          );
          variables
            ..add(Variable<String>(conversationId ?? ''))
            ..add(Variable<String>(bookId ?? ''));
          break;
        case AiMemoryMode.allBooks:
          clauses.add(
            "((scope = 'conversation' AND source_conversation_id = ?) OR "
            "(scope = 'book' AND book_id = ?) OR scope = 'user')",
          );
          variables
            ..add(Variable<String>(conversationId ?? ''))
            ..add(Variable<String>(bookId ?? ''));
          break;
      }
    } else if (bookId != null) {
      clauses.add(
        "(book_id = ? OR scope = 'user' OR "
        "(scope = 'conversation' AND source_conversation_id IN "
        "(SELECT id FROM ai_conversations WHERE book_id = ?)))",
      );
      variables
        ..add(Variable<String>(bookId))
        ..add(Variable<String>(bookId));
    }
    if (scope != null) {
      clauses.add('scope = ?');
      variables.add(Variable<String>(scope.name));
    }
    if (status != null) {
      clauses.add('status = ?');
      variables.add(Variable<String>(status.name));
    }
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_memories
WHERE ${clauses.join(' AND ')}
ORDER BY updated_at DESC, rowid DESC
LIMIT ?
''',
      variables: [...variables, Variable<int>(limit.clamp(1, 300).toInt())],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _memoryFromRow(row)];
  }

  Future<AiMemory?> get(String id) async {
    final row = await _db.customSelect(
      'SELECT * FROM ai_memories WHERE id = ?',
      variables: [Variable<String>(id)],
      readsFrom: {},
    ).getSingleOrNull();
    return row == null ? null : _memoryFromRow(row);
  }

  Future<void> activate(String id, {String actor = 'user'}) {
    return _transition(id, AiMemoryStatus.active, 'activated', actor);
  }

  Future<void> reject(String id, {String actor = 'user'}) {
    return _transition(id, AiMemoryStatus.rejected, 'rejected', actor);
  }

  Future<void> revoke(String id, {String actor = 'user'}) {
    return _transition(id, AiMemoryStatus.revoked, 'revoked', actor);
  }

  Future<AiMemory> update({
    required String id,
    required String key,
    required Map<String, Object?> value,
    required String displayText,
    AiMemoryKind? kind,
    double? confidence,
    DateTime? expiresAt,
    String actor = 'user',
  }) async {
    final current = await get(id);
    if (current == null) {
      throw const AiMemoryException('记忆不存在。');
    }
    AiMemorySafety.validate(
      key: key,
      displayText: displayText,
      value: value,
    );
    final now = _clock().toUtc();
    final next = AiMemory(
      id: current.id,
      scope: current.scope,
      bookId: current.bookId,
      kind: kind ?? current.kind,
      key: key.trim(),
      value: Map.unmodifiable(value),
      displayText: displayText.trim(),
      status: current.status,
      confidence: (confidence ?? current.confidence).clamp(0, 1).toDouble(),
      sourceConversationId: current.sourceConversationId,
      createdAt: current.createdAt,
      updatedAt: now,
      expiresAt: expiresAt ?? current.expiresAt,
      lastUsedAt: current.lastUsedAt,
      revision: current.revision + 1,
    );
    await _db.transaction(() async {
      await _db.customStatement(
        '''
UPDATE ai_memories
SET kind = ?, key = ?, value_json = ?, display_text = ?, confidence = ?,
    updated_at = ?, expires_at = ?, revision = ?
WHERE id = ? AND revision = ?
''',
        [
          next.kind.name,
          next.key,
          jsonEncode(next.value),
          next.displayText,
          next.confidence,
          now.millisecondsSinceEpoch,
          next.expiresAt?.millisecondsSinceEpoch,
          next.revision,
          id,
          current.revision,
        ],
      );
      await _appendEvent(
        memoryId: id,
        event: 'updated',
        actor: actor,
        before: _memoryPayload(current),
        after: _memoryPayload(next),
      );
    });
    return next;
  }

  Future<void> _transition(
    String id,
    AiMemoryStatus status,
    String event,
    String actor,
  ) async {
    final current = await get(id);
    if (current == null) {
      throw const AiMemoryException('记忆不存在。');
    }
    if (current.status == status) return;
    final now = _clock().toUtc();
    await _db.transaction(() async {
      await _db.customStatement(
        '''
UPDATE ai_memories
SET status = ?, updated_at = ?, revision = ?
WHERE id = ? AND revision = ?
''',
        [
          status.name,
          now.millisecondsSinceEpoch,
          current.revision + 1,
          id,
          current.revision,
        ],
      );
      await _appendEvent(
        memoryId: id,
        event: event,
        actor: actor,
        before: {'status': current.status.name},
        after: {'status': status.name},
      );
    });
  }

  Future<int> expireDue() async {
    final now = _clock().toUtc().millisecondsSinceEpoch;
    return _db.customUpdate(
      '''
UPDATE ai_memories
SET status = 'expired', updated_at = ?, revision = revision + 1
WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= ?
''',
      variables: [Variable<int>(now), Variable<int>(now)],
      updates: {},
    );
  }

  Future<void> clearBook(String bookId) async {
    await _db.customStatement(
      '''
DELETE FROM ai_memory_events
WHERE memory_id IN (
  SELECT id FROM ai_memories
  WHERE (scope IN ('book', 'conversation') AND book_id = ?)
     OR (scope = 'conversation' AND source_conversation_id IN
         (SELECT id FROM ai_conversations WHERE book_id = ?))
)
''',
      [bookId, bookId],
    );
    await _db.customStatement(
      '''
DELETE FROM ai_memories
WHERE (scope IN ('book', 'conversation') AND book_id = ?)
   OR (scope = 'conversation' AND source_conversation_id IN
       (SELECT id FROM ai_conversations WHERE book_id = ?))
''',
      [bookId, bookId],
    );
  }

  Future<void> deleteForConversation(String conversationId) async {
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
  }

  Future<void> deleteForBook(String bookId) async {
    await clearBook(bookId);
  }

  Future<List<AiMemoryEvent>> events(String memoryId) async {
    final rows = await _db.customSelect(
      'SELECT * FROM ai_memory_events WHERE memory_id = ? '
      'ORDER BY created_at ASC, rowid ASC',
      variables: [Variable<String>(memoryId)],
      readsFrom: {},
    ).get();
    return [
      for (final row in rows)
        AiMemoryEvent(
          id: row.read<String>('id'),
          memoryId: row.read<String>('memory_id'),
          event: row.read<String>('event'),
          actor: row.read<String>('actor'),
          before: _decodeMap(row.readNullable<String>('before_json')),
          after: _decodeMap(row.readNullable<String>('after_json')),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('created_at'),
            isUtc: true,
          ),
        ),
    ];
  }

  Future<void> _appendEvent({
    required String memoryId,
    required String event,
    required String actor,
    Map<String, Object?>? before,
    Map<String, Object?>? after,
  }) {
    return _db.customStatement(
      '''
INSERT INTO ai_memory_events
  (id, memory_id, event, actor, before_json, after_json, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
''',
      [
        _newId(),
        memoryId,
        event,
        actor,
        before == null ? null : jsonEncode(before),
        after == null ? null : jsonEncode(after),
        _clock().toUtc().millisecondsSinceEpoch,
      ],
    );
  }

  static Map<String, Object?> _memoryPayload(AiMemory memory) {
    return {
      'scope': memory.scope.name,
      'kind': memory.kind.name,
      'key': memory.key,
      'display_text': memory.displayText,
      'status': memory.status.name,
      'confidence': memory.confidence,
      'revision': memory.revision,
    };
  }

  static Map<String, Object?>? _decodeMap(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) {
      return {
        for (final entry in decoded.entries) entry.key.toString(): entry.value
      };
    }
    return null;
  }

  static AiMemory _memoryFromRow(QueryRow row) {
    return AiMemory(
      id: row.read<String>('id'),
      scope: AiMemoryScope.tryParse(row.read<String>('scope')) ??
          AiMemoryScope.book,
      bookId: row.readNullable<String>('book_id'),
      kind: AiMemoryKind.tryParse(row.read<String>('kind')) ??
          AiMemoryKind.writingPreference,
      key: row.read<String>('key'),
      value: _decodeMap(row.read<String>('value_json')) ?? const {},
      displayText: row.read<String>('display_text'),
      status: AiMemoryStatus.tryParse(row.read<String>('status')),
      confidence: row.read<double>('confidence'),
      sourceConversationId: row.read<String>('source_conversation_id'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('updated_at'),
        isUtc: true,
      ),
      expiresAt: _nullableDate(row.readNullable<int>('expires_at')),
      lastUsedAt: _nullableDate(row.readNullable<int>('last_used_at')),
      revision: row.read<int>('revision'),
    );
  }

  static DateTime? _nullableDate(int? epoch) => epoch == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true);
}
