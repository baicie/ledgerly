import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/database.dart';
import '../chat/chat_models.dart';
import '../chat/turn_intent.dart';
import 'reasoning_level.dart';

class AiAgentRun {
  const AiAgentRun({
    required this.id,
    required this.conversationId,
    required this.bookId,
    required this.userMessageId,
    required this.reasoningLevel,
    required this.executionMode,
    required this.memoryMode,
    required this.intent,
    required this.startedAt,
    this.status = 'running',
    this.toolRounds = 0,
    this.completedAt,
    this.failureCode,
  });

  final String id;
  final String conversationId;
  final String bookId;
  final String userMessageId;
  final AiReasoningLevel reasoningLevel;
  final String executionMode;
  final String memoryMode;
  final TurnIntentKind intent;
  final String status;
  final int toolRounds;
  final DateTime startedAt;
  final DateTime? completedAt;
  final String? failureCode;
}

class AiAgentRunStore {
  AiAgentRunStore(
    this._db, {
    String Function()? idGenerator,
    DateTime Function()? clock,
  })  : _newId = idGenerator ?? (() => const Uuid().v4()),
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final String Function() _newId;
  final DateTime Function() _clock;

  Future<AiAgentRun> start({
    required String conversationId,
    required String bookId,
    required String userMessageId,
    required AiReasoningLevel reasoningLevel,
    required String executionMode,
    required String memoryMode,
    required TurnIntentKind intent,
  }) async {
    final run = AiAgentRun(
      id: _newId(),
      conversationId: conversationId,
      bookId: bookId,
      userMessageId: userMessageId,
      reasoningLevel: reasoningLevel,
      executionMode: executionMode,
      memoryMode: memoryMode,
      intent: intent,
      startedAt: _clock().toUtc(),
    );
    await _db.customStatement(
      '''
INSERT INTO ai_agent_runs
  (id, conversation_id, book_id, user_message_id, reasoning_level,
   execution_mode, memory_mode, intent, status, tool_rounds, started_at,
   completed_at, failure_code)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, NULL, NULL)
''',
      [
        run.id,
        run.conversationId,
        run.bookId,
        run.userMessageId,
        run.reasoningLevel.name,
        run.executionMode,
        run.memoryMode,
        run.intent.name,
        run.status,
        run.startedAt.millisecondsSinceEpoch,
      ],
    );
    return run;
  }

  Future<void> recordObservation({
    required String runId,
    required ChatToolObservation observation,
    String visibility = 'model',
  }) {
    return _db.customStatement(
      '''
INSERT INTO ai_tool_observations
  (id, run_id, tool_name, arguments_json, result_json, result_visibility,
   created_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
''',
      [
        _newId(),
        runId,
        observation.tool,
        jsonEncode(observation.arguments),
        jsonEncode(observation.result),
        visibility,
        _clock().toUtc().millisecondsSinceEpoch,
      ],
    );
  }

  Future<void> updateToolRounds({
    required String runId,
    required int toolRounds,
  }) {
    return _db.customStatement(
      'UPDATE ai_agent_runs SET tool_rounds = ? WHERE id = ?',
      [toolRounds, runId],
    );
  }

  Future<void> complete(String runId, {int? toolRounds}) {
    return _db.customStatement(
      '''
UPDATE ai_agent_runs
SET status = 'completed', completed_at = ?, failure_code = NULL
    ${toolRounds == null ? '' : ', tool_rounds = ?'}
WHERE id = ? AND status = 'running'
''',
      [
        _clock().toUtc().millisecondsSinceEpoch,
        if (toolRounds != null) toolRounds,
        runId,
      ],
    );
  }

  Future<void> fail(String runId, {required String failureCode}) {
    return _db.customStatement(
      '''
UPDATE ai_agent_runs
SET status = 'failed', completed_at = ?, failure_code = ?
WHERE id = ? AND status = 'running'
''',
      [
        _clock().toUtc().millisecondsSinceEpoch,
        failureCode,
        runId,
      ],
    );
  }

  Future<List<AiAgentRun>> recentRuns({
    required String bookId,
    int limit = 50,
  }) async {
    final rows = await _db.customSelect(
      '''
SELECT * FROM ai_agent_runs
WHERE book_id = ?
ORDER BY started_at DESC, rowid DESC
LIMIT ?
''',
      variables: [
        Variable<String>(bookId),
        Variable<int>(limit.clamp(1, 200).toInt()),
      ],
      readsFrom: {},
    ).get();
    return [
      for (final row in rows)
        AiAgentRun(
          id: row.read<String>('id'),
          conversationId: row.read<String>('conversation_id'),
          bookId: row.read<String>('book_id'),
          userMessageId: row.read<String>('user_message_id'),
          reasoningLevel: AiReasoningLevel.tryParse(
            row.read<String>('reasoning_level'),
          ),
          executionMode: row.read<String>('execution_mode'),
          memoryMode: row.read<String>('memory_mode'),
          intent: TurnIntentKind.values.firstWhere(
            (value) => value.name == row.read<String>('intent'),
            orElse: () => TurnIntentKind.read,
          ),
          status: row.read<String>('status'),
          toolRounds: row.read<int>('tool_rounds'),
          startedAt: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('started_at'),
            isUtc: true,
          ),
          completedAt: _nullableDate(row.readNullable<int>('completed_at')),
          failureCode: row.readNullable<String>('failure_code'),
        ),
    ];
  }

  static DateTime? _nullableDate(int? epoch) => epoch == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true);
}

class AiAuditEvent {
  const AiAuditEvent({
    required this.id,
    required this.bookId,
    required this.actor,
    required this.executionMode,
    required this.risk,
    required this.entity,
    required this.result,
    required this.autonomous,
    required this.createdAt,
    this.conversationId,
    this.planId,
    this.failureCode,
  });

  final String id;
  final String bookId;
  final String? conversationId;
  final String? planId;
  final String actor;
  final String executionMode;
  final String risk;
  final List<Map<String, Object?>> entity;
  final String result;
  final String? failureCode;
  final bool autonomous;
  final DateTime createdAt;
}

class AiAuditStore {
  AiAuditStore(
    this._db, {
    String Function()? idGenerator,
    DateTime Function()? clock,
  })  : _newId = idGenerator ?? (() => const Uuid().v4()),
        _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final String Function() _newId;
  final DateTime Function() _clock;

  Future<AiAuditEvent> record({
    required String bookId,
    required String actor,
    required String executionMode,
    required String risk,
    required List<Map<String, Object?>> entity,
    required String result,
    required bool autonomous,
    String? conversationId,
    String? planId,
    String? failureCode,
  }) async {
    final event = AiAuditEvent(
      id: _newId(),
      bookId: bookId,
      conversationId: conversationId,
      planId: planId,
      actor: actor,
      executionMode: executionMode,
      risk: risk,
      entity: entity,
      result: result,
      failureCode: failureCode,
      autonomous: autonomous,
      createdAt: _clock().toUtc(),
    );
    await _db.customStatement(
      '''
INSERT INTO ai_audit_events
  (id, book_id, conversation_id, plan_id, actor, execution_mode, risk,
   entity_json, result, failure_code, autonomous, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      [
        event.id,
        event.bookId,
        event.conversationId,
        event.planId,
        event.actor,
        event.executionMode,
        event.risk,
        jsonEncode(event.entity),
        event.result,
        event.failureCode,
        event.autonomous ? 1 : 0,
        event.createdAt.millisecondsSinceEpoch,
      ],
    );
    return event;
  }
}
