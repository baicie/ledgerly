import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/database.dart';
import '../chat/action_plan.dart';
import '../chat/chat_models.dart';
import '../chat/turn_intent.dart';
import 'reasoning_level.dart';

abstract final class AiAgentRunStatus {
  static const running = 'running';
  static const paused = 'paused';
  static const awaitingConfirmation = 'awaitingConfirmation';
  static const stopped = 'stopped';
  static const completed = 'completed';
  static const failed = 'failed';
}

enum AiAgentStepStatus {
  pending,
  running,
  awaitingConfirmation,
  completed,
  failed,
  cancelled;

  static AiAgentStepStatus fromStorage(String? value) {
    for (final status in values) {
      if (status.name == value) return status;
    }
    return completed;
  }
}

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
    this.status = AiAgentRunStatus.running,
    this.toolRounds = 0,
    this.completedAt,
    this.failureCode,
    this.revision = 0,
    this.nextSequence = 0,
    this.remainingRequests = 0,
    this.remainingAutonomousPlans = 0,
    this.pauseReason,
    this.taskSummary = const {},
    this.taskSummaryVersion = 0,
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
  final int revision;
  final int nextSequence;
  final int remainingRequests;
  final int remainingAutonomousPlans;
  final String? pauseReason;
  final Map<String, Object?> taskSummary;
  final int taskSummaryVersion;

  bool get hasCheckpoint => taskSummaryVersion > 0;

  bool get isLegacyCheckpoint => taskSummaryVersion <= 0;

  bool get isResumable =>
      hasCheckpoint &&
      status != AiAgentRunStatus.completed &&
      status != AiAgentRunStatus.failed;
}

class AiAgentStep {
  const AiAgentStep({
    required this.id,
    required this.runId,
    required this.toolName,
    required this.arguments,
    required this.result,
    required this.visibility,
    required this.status,
    required this.createdAt,
    this.stepKey,
    this.stepOrder,
    this.planId,
  });

  final String id;
  final String runId;
  final String? stepKey;
  final int? stepOrder;
  final String toolName;
  final Map<String, dynamic> arguments;
  final Map<String, dynamic> result;
  final String visibility;
  final AiAgentStepStatus status;
  final String? planId;
  final DateTime createdAt;

  bool get isLegacy => stepKey == null;
}

class AiAgentStepReservation {
  const AiAgentStepReservation({
    required this.step,
    required this.run,
    required this.created,
  });

  final AiAgentStep step;
  final AiAgentRun run;
  final bool created;
}

class AiAgentStepOutcome {
  const AiAgentStepOutcome({
    required this.step,
    this.planStatus,
    this.planRevision,
    this.planExecutionId,
    this.planAppliedAt,
    this.planExpiresAt,
  });

  final AiAgentStep step;
  final AiActionPlanStatus? planStatus;
  final int? planRevision;
  final String? planExecutionId;
  final DateTime? planAppliedAt;
  final DateTime? planExpiresAt;

  bool get hasBoundPlan => step.planId != null;

  /// The plan table is authoritative once a step is bound to a plan.
  String get effectiveStatus {
    final plan = planStatus;
    if (plan != null) return plan.name;
    return step.status.name;
  }

  bool get planApplied => planStatus == AiActionPlanStatus.applied;
}

class AiAgentRunBusyException implements Exception {
  const AiAgentRunBusyException();

  @override
  String toString() => '当前会话已有未完成的运行。';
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
    int? remainingRequests,
    int? remainingAutonomousPlans,
    Map<String, Object?> taskSummary = const {},
    int taskSummaryVersion = 1,
    bool exclusive = false,
  }) async {
    if (taskSummaryVersion < 1) {
      throw ArgumentError.value(
        taskSummaryVersion,
        'taskSummaryVersion',
        'must be positive',
      );
    }
    final requestBudget = remainingRequests ??
        (reasoningLevel.maxToolRounds < 0
            ? 4
            : reasoningLevel.maxToolRounds + 4);
    final autonomousBudget = remainingAutonomousPlans ?? 3;
    if (requestBudget < 0) {
      throw ArgumentError.value(
        requestBudget,
        'remainingRequests',
        'must not be negative',
      );
    }
    if (autonomousBudget < 0) {
      throw ArgumentError.value(
        autonomousBudget,
        'remainingAutonomousPlans',
        'must not be negative',
      );
    }
    Future<AiAgentRun> insertRun() async {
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
        nextSequence: 1,
        remainingRequests: requestBudget,
        remainingAutonomousPlans: autonomousBudget,
        taskSummary: Map.unmodifiable(taskSummary),
        taskSummaryVersion: taskSummaryVersion,
      );
      await _db.customStatement(
        """
INSERT INTO ai_agent_runs
  (id, conversation_id, book_id, user_message_id, reasoning_level,
   execution_mode, memory_mode, intent, status, tool_rounds, started_at,
   completed_at, failure_code, revision, next_sequence, remaining_requests,
   remaining_autonomous_plans, pause_reason, task_summary_json,
   task_summary_version)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, NULL, NULL, 0, 1, ?, ?, NULL, ?, ?)
""",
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
          run.remainingRequests,
          run.remainingAutonomousPlans,
          jsonEncode(run.taskSummary),
          run.taskSummaryVersion,
        ],
      );
      return run;
    }

    if (!exclusive) return insertRun();
    return _db.transaction(() async {
      final active = await _db.customSelect(
        """
SELECT 1 FROM ai_agent_runs
WHERE conversation_id = ? AND book_id = ? AND task_summary_version > 0
  AND status IN ('running', 'paused', 'awaitingConfirmation', 'stopped')
LIMIT 1
""",
        variables: [
          Variable<String>(conversationId),
          Variable<String>(bookId),
        ],
        readsFrom: {},
      ).getSingleOrNull();
      if (active != null) throw const AiAgentRunBusyException();
      return insertRun();
    });
  }

  Future<AiAgentRun?> loadRun(String runId) async {
    final row = await _db.customSelect(
      'SELECT * FROM ai_agent_runs WHERE id = ? LIMIT 1',
      variables: [Variable<String>(runId)],
      readsFrom: {},
    ).getSingleOrNull();
    return row == null ? null : _runFromRow(row);
  }

  Future<AiAgentRun?> runForUserMessage({
    required String bookId,
    required String userMessageId,
  }) async {
    final row = await _db.customSelect(
      """
SELECT * FROM ai_agent_runs
WHERE book_id = ? AND user_message_id = ?
ORDER BY started_at DESC, rowid DESC
LIMIT 1
""",
      variables: [
        Variable<String>(bookId),
        Variable<String>(userMessageId),
      ],
      readsFrom: {},
    ).getSingleOrNull();
    return row == null ? null : _runFromRow(row);
  }

  Future<List<AiAgentRun>> resumableRuns({
    required String bookId,
    int limit = 50,
  }) async {
    final rows = await _db.customSelect(
      """
SELECT * FROM ai_agent_runs
WHERE book_id = ? AND task_summary_version > 0
  AND status NOT IN ('completed', 'failed')
ORDER BY started_at DESC, rowid DESC
LIMIT ?
""",
      variables: [
        Variable<String>(bookId),
        Variable<int>(limit.clamp(1, 200).toInt()),
      ],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _runFromRow(row)];
  }

  Future<AiAgentRun?> activeRunForConversation({
    required String conversationId,
    required String bookId,
  }) async {
    final rows = await _db.customSelect(
      """
SELECT * FROM ai_agent_runs
WHERE conversation_id = ? AND book_id = ? AND task_summary_version > 0
  AND status IN ('running', 'paused', 'awaitingConfirmation', 'stopped')
ORDER BY started_at DESC, rowid DESC
LIMIT 1
""",
      variables: [
        Variable<String>(conversationId),
        Variable<String>(bookId),
      ],
      readsFrom: {},
    ).getSingleOrNull();
    return rows == null ? null : _runFromRow(rows);
  }

  Future<void> recordObservation({
    required String runId,
    required ChatToolObservation observation,
    String visibility = 'model',
    String? stepKey,
    String status = 'completed',
    String? planId,
  }) async {
    final now = _clock().toUtc().millisecondsSinceEpoch;
    final argumentsJson = jsonEncode(observation.arguments);
    final resultJson = jsonEncode(observation.result);
    if (stepKey == null) {
      await _db.customStatement(
        """
INSERT INTO ai_tool_observations
  (id, run_id, tool_name, arguments_json, result_json, result_visibility,
   created_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
""",
        [
          _newId(),
          runId,
          observation.tool,
          argumentsJson,
          resultJson,
          visibility,
          now,
        ],
      );
      return;
    }
    await _db.transaction(() async {
      final existing = await _stepByKey(runId, stepKey);
      if (existing == null) {
        await _db.customStatement(
          """
INSERT INTO ai_tool_observations
  (id, run_id, tool_name, arguments_json, result_json, result_visibility,
   created_at, local_step_key, step_order, status, plan_id)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?)
""",
          [
            _newId(),
            runId,
            observation.tool,
            argumentsJson,
            resultJson,
            visibility,
            now,
            stepKey,
            status,
            planId,
          ],
        );
        return;
      }
      await _db.customUpdate(
        """
UPDATE ai_tool_observations
SET tool_name = ?, arguments_json = ?, result_json = ?,
    result_visibility = ?, status = ?,
    plan_id = CASE WHEN plan_id IS NULL THEN ? ELSE plan_id END
WHERE id = ?
""",
        variables: [
          Variable<String>(observation.tool),
          Variable<String>(argumentsJson),
          Variable<String>(resultJson),
          Variable<String>(visibility),
          Variable<String>(status),
          Variable<String>(planId),
          Variable<String>(existing.id),
        ],
        updates: {},
      );
    });
  }

  Future<bool> updateStepStatus({
    required String runId,
    required String stepKey,
    required AiAgentStepStatus status,
    String? planId,
  }) async {
    final updated = await _db.customUpdate(
      """
UPDATE ai_tool_observations
SET status = ?,
    plan_id = CASE WHEN plan_id IS NULL THEN ? ELSE plan_id END
WHERE run_id = ? AND local_step_key = ?
""",
      variables: [
        Variable<String>(status.name),
        Variable<String>(planId),
        Variable<String>(runId),
        Variable<String>(stepKey),
      ],
      updates: {},
    );
    return updated == 1;
  }

  Future<void> updateToolRounds({
    required String runId,
    required int toolRounds,
  }) {
    return _db.customStatement(
      """
UPDATE ai_agent_runs
SET tool_rounds = ?, revision = revision + 1
WHERE id = ?
""",
      [toolRounds, runId],
    );
  }

  Future<bool> updateCheckpoint({
    required String runId,
    required int expectedRevision,
    String? status,
    String? pauseReason,
    bool clearPauseReason = false,
    Map<String, Object?>? taskSummary,
    int? taskSummaryVersion,
    int? remainingRequests,
    int? remainingAutonomousPlans,
    int? nextSequence,
    int? toolRounds,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    String? failureCode,
    bool clearFailureCode = false,
  }) async {
    if (remainingRequests != null && remainingRequests < 0) {
      throw ArgumentError.value(
        remainingRequests,
        'remainingRequests',
        'must not be negative',
      );
    }
    if (remainingAutonomousPlans != null && remainingAutonomousPlans < 0) {
      throw ArgumentError.value(
        remainingAutonomousPlans,
        'remainingAutonomousPlans',
        'must not be negative',
      );
    }
    if (nextSequence != null && nextSequence < 0) {
      throw ArgumentError.value(
        nextSequence,
        'nextSequence',
        'must not be negative',
      );
    }
    if (taskSummaryVersion != null && taskSummaryVersion < 1) {
      throw ArgumentError.value(
        taskSummaryVersion,
        'taskSummaryVersion',
        'must be positive',
      );
    }
    final sets = <String>['revision = revision + 1'];
    final variables = <Variable<Object>>[];
    if (status != null) {
      sets.add('status = ?');
      variables.add(Variable<String>(status));
    }
    if (pauseReason != null) {
      sets.add('pause_reason = ?');
      variables.add(Variable<String>(pauseReason));
    } else if (clearPauseReason) {
      sets.add('pause_reason = NULL');
    }
    if (taskSummary != null) {
      sets.add('task_summary_json = ?');
      variables.add(Variable<String>(jsonEncode(taskSummary)));
      sets.add('task_summary_version = ?');
      variables.add(Variable<int>(taskSummaryVersion ?? 1));
    } else if (taskSummaryVersion != null) {
      sets.add('task_summary_version = ?');
      variables.add(Variable<int>(taskSummaryVersion));
    }
    if (remainingRequests != null) {
      sets.add('remaining_requests = ?');
      variables.add(Variable<int>(remainingRequests));
    }
    if (remainingAutonomousPlans != null) {
      sets.add('remaining_autonomous_plans = ?');
      variables.add(Variable<int>(remainingAutonomousPlans));
    }
    if (nextSequence != null) {
      sets.add('next_sequence = ?');
      variables.add(Variable<int>(nextSequence));
    }
    if (toolRounds != null) {
      sets.add('tool_rounds = ?');
      variables.add(Variable<int>(toolRounds));
    }
    if (completedAt != null) {
      sets.add('completed_at = ?');
      variables.add(Variable<int>(completedAt.toUtc().millisecondsSinceEpoch));
    } else if (clearCompletedAt) {
      sets.add('completed_at = NULL');
    }
    if (failureCode != null) {
      sets.add('failure_code = ?');
      variables.add(Variable<String>(failureCode));
    } else if (clearFailureCode) {
      sets.add('failure_code = NULL');
    }
    variables.add(Variable<String>(runId));
    variables.add(Variable<int>(expectedRevision));
    final updated = await _db.customUpdate(
      """
UPDATE ai_agent_runs
SET ${sets.join(', ')}
WHERE id = ? AND revision = ? AND task_summary_version > 0
""",
      variables: variables,
      updates: {},
    );
    return updated == 1;
  }

  Future<bool> pause({
    required String runId,
    required String pauseReason,
    required int expectedRevision,
  }) {
    return updateCheckpoint(
      runId: runId,
      expectedRevision: expectedRevision,
      status: AiAgentRunStatus.paused,
      pauseReason: pauseReason,
    );
  }

  Future<bool> reserveAutonomousPlan({
    required String runId,
    int? expectedRevision,
  }) async {
    return _db.transaction(() async {
      final run = await loadRun(runId);
      if (run == null ||
          !run.hasCheckpoint ||
          run.status != AiAgentRunStatus.running) {
        return false;
      }
      if (expectedRevision != null && run.revision != expectedRevision) {
        return false;
      }
      if (run.remainingAutonomousPlans <= 0) return false;
      final updated = await _db.customUpdate(
        """
UPDATE ai_agent_runs
SET remaining_autonomous_plans = remaining_autonomous_plans - 1,
    revision = revision + 1
WHERE id = ? AND status = ? AND revision = ?
  AND remaining_autonomous_plans > 0 AND task_summary_version > 0
""",
        variables: [
          Variable<String>(runId),
          Variable<String>(AiAgentRunStatus.running),
          Variable<int>(run.revision),
        ],
        updates: {},
      );
      return updated == 1;
    });
  }

  Future<AiAgentStepReservation?> reserveStep({
    required String runId,
    required String stepKey,
    required String toolName,
    Map<String, dynamic> arguments = const {},
    int? expectedRevision,
    bool consumeRequest = true,
  }) async {
    if (stepKey.trim().isEmpty) {
      throw ArgumentError.value(stepKey, 'stepKey', 'must not be empty');
    }
    if (toolName.trim().isEmpty) {
      throw ArgumentError.value(toolName, 'toolName', 'must not be empty');
    }
    return _db.transaction(() async {
      final run = await loadRun(runId);
      if (run == null || !run.hasCheckpoint) return null;
      final existing = await _stepByKey(runId, stepKey);
      if (existing != null) {
        return AiAgentStepReservation(
          step: existing,
          run: run,
          created: false,
        );
      }
      if (run.status != AiAgentRunStatus.running) return null;
      if (expectedRevision != null && run.revision != expectedRevision) {
        return null;
      }
      if (consumeRequest && run.remainingRequests <= 0) return null;
      final order = run.nextSequence <= 0 ? 1 : run.nextSequence;
      final updated = await _db.customUpdate(
        """
UPDATE ai_agent_runs
SET tool_rounds = tool_rounds + 1,
    next_sequence = ?,
    ${consumeRequest ? 'remaining_requests = remaining_requests - 1,' : ''}
    revision = revision + 1
WHERE id = ? AND status = ? AND revision = ?
  ${consumeRequest ? 'AND remaining_requests > 0' : ''}
  AND task_summary_version > 0
""",
        variables: [
          Variable<int>(order + 1),
          Variable<String>(runId),
          Variable<String>(AiAgentRunStatus.running),
          Variable<int>(run.revision),
        ],
        updates: {},
      );
      if (updated != 1) return null;
      final now = _clock().toUtc();
      final step = AiAgentStep(
        id: _newId(),
        runId: runId,
        stepKey: stepKey,
        stepOrder: order,
        toolName: toolName,
        arguments: Map.unmodifiable(arguments),
        result: const {},
        visibility: 'pending',
        status: AiAgentStepStatus.running,
        createdAt: now,
      );
      await _db.customStatement(
        """
INSERT INTO ai_tool_observations
  (id, run_id, tool_name, arguments_json, result_json, result_visibility,
   created_at, local_step_key, step_order, status, plan_id)
VALUES (?, ?, ?, ?, '{}', 'pending', ?, ?, ?, 'running', NULL)
""",
        [
          step.id,
          step.runId,
          step.toolName,
          jsonEncode(step.arguments),
          now.millisecondsSinceEpoch,
          stepKey,
          order,
        ],
      );
      final updatedRun = await loadRun(runId);
      return AiAgentStepReservation(
        step: step,
        run: updatedRun ?? run,
        created: true,
      );
    });
  }

  Future<bool> bindStepPlan({
    required String runId,
    required String stepKey,
    required String planId,
    int? expectedRevision,
  }) async {
    try {
      return await _db.transaction(() async {
        final run = await loadRun(runId);
        if (run == null || !run.hasCheckpoint) return false;
        final step = await _stepByKey(runId, stepKey);
        if (step == null) return false;
        if (step.planId != null) return step.planId == planId;
        if (expectedRevision != null && run.revision != expectedRevision) {
          return false;
        }
        final planRow = await _db.customSelect(
          """
SELECT book_id, conversation_id, user_message_id
FROM ai_action_plans
WHERE id = ?
LIMIT 1
""",
          variables: [Variable<String>(planId)],
          readsFrom: {},
        ).getSingleOrNull();
        if (planRow == null) return false;
        if (planRow.read<String>('book_id') != run.bookId ||
            planRow.read<String>('conversation_id') != run.conversationId) {
          return false;
        }
        final planUserMessage = planRow.readNullable<String>('user_message_id');
        if (planUserMessage != null && planUserMessage != run.userMessageId) {
          return false;
        }
        final bound = await _db.customUpdate(
          """
UPDATE ai_tool_observations
SET plan_id = ?
WHERE run_id = ? AND local_step_key = ? AND plan_id IS NULL
""",
          variables: [
            Variable<String>(planId),
            Variable<String>(runId),
            Variable<String>(stepKey),
          ],
          updates: {},
        );
        if (bound != 1) throw const _AgentStoreRollback();
        final updatedRun = await _db.customUpdate(
          """
UPDATE ai_agent_runs
SET revision = revision + 1
WHERE id = ? AND revision = ? AND task_summary_version > 0
""",
          variables: [
            Variable<String>(runId),
            Variable<int>(run.revision),
          ],
          updates: {},
        );
        if (updatedRun != 1) throw const _AgentStoreRollback();
        return true;
      });
    } on _AgentStoreRollback {
      return false;
    }
  }

  Future<AiAgentStep?> step({
    required String runId,
    required String stepKey,
  }) {
    return _stepByKey(runId, stepKey);
  }

  Future<List<AiAgentStep>> stepsForRun(String runId) async {
    final rows = await _db.customSelect(
      """
SELECT * FROM ai_tool_observations
WHERE run_id = ?
ORDER BY CASE WHEN step_order IS NULL THEN 1 ELSE 0 END,
         step_order ASC, created_at ASC, rowid ASC
""",
      variables: [Variable<String>(runId)],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _stepFromRow(row)];
  }

  Future<AiAgentStepOutcome?> stepOutcome({
    required String runId,
    required String stepKey,
  }) async {
    final row = await _db.customSelect(
      """
SELECT s.*,
       p.status AS plan_status,
       p.revision AS plan_revision,
       p.execution_id AS plan_execution_id,
       p.applied_at AS plan_applied_at,
       p.expires_at AS plan_expires_at
FROM ai_tool_observations s
LEFT JOIN ai_action_plans p ON p.id = s.plan_id
WHERE s.run_id = ? AND s.local_step_key = ?
LIMIT 1
""",
      variables: [
        Variable<String>(runId),
        Variable<String>(stepKey),
      ],
      readsFrom: {},
    ).getSingleOrNull();
    if (row == null) return null;
    final rawPlanStatus = row.readNullable<String>('plan_status');
    return AiAgentStepOutcome(
      step: _stepFromRow(row),
      planStatus: rawPlanStatus == null
          ? null
          : AiActionPlanStatus.fromStorage(rawPlanStatus),
      planRevision: row.readNullable<int>('plan_revision'),
      planExecutionId: row.readNullable<String>('plan_execution_id'),
      planAppliedAt: _nullableDate(row.readNullable<int>('plan_applied_at')),
      planExpiresAt: _nullableDate(row.readNullable<int>('plan_expires_at')),
    );
  }

  Future<void> complete(String runId, {int? toolRounds}) {
    return _db.customStatement(
      """
UPDATE ai_agent_runs
SET status = 'completed', completed_at = ?, failure_code = NULL,
    pause_reason = NULL, revision = revision + 1
    ${toolRounds == null ? '' : ', tool_rounds = ?'}
WHERE id = ? AND status = 'running'
""",
      [
        _clock().toUtc().millisecondsSinceEpoch,
        if (toolRounds != null) toolRounds,
        runId,
      ],
    );
  }

  Future<void> fail(String runId, {required String failureCode}) {
    return _db.customStatement(
      """
UPDATE ai_agent_runs
SET status = 'failed', completed_at = ?, failure_code = ?,
    pause_reason = NULL, revision = revision + 1
WHERE id = ? AND status = 'running'
""",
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
      """
SELECT * FROM ai_agent_runs
WHERE book_id = ?
ORDER BY started_at DESC, rowid DESC
LIMIT ?
""",
      variables: [
        Variable<String>(bookId),
        Variable<int>(limit.clamp(1, 200).toInt()),
      ],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _runFromRow(row)];
  }

  Future<AiAgentStep?> _stepByKey(String runId, String stepKey) async {
    final row = await _db.customSelect(
      """
SELECT * FROM ai_tool_observations
WHERE run_id = ? AND local_step_key = ?
LIMIT 1
""",
      variables: [
        Variable<String>(runId),
        Variable<String>(stepKey),
      ],
      readsFrom: {},
    ).getSingleOrNull();
    return row == null ? null : _stepFromRow(row);
  }

  AiAgentRun _runFromRow(QueryRow row) {
    return AiAgentRun(
      id: row.read<String>('id'),
      conversationId: row.read<String>('conversation_id'),
      bookId: row.read<String>('book_id'),
      userMessageId: row.read<String>('user_message_id'),
      reasoningLevel: AiReasoningLevel.tryParse(
        row.readNullable<String>('reasoning_level'),
      ),
      executionMode: row.read<String>('execution_mode'),
      memoryMode: row.read<String>('memory_mode'),
      intent: TurnIntentKind.values.firstWhere(
        (value) => value.name == row.read<String>('intent'),
        orElse: () => TurnIntentKind.read,
      ),
      status: row.read<String>('status'),
      toolRounds: row.readNullable<int>('tool_rounds') ?? 0,
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('started_at'),
        isUtc: true,
      ),
      completedAt: _nullableDate(row.readNullable<int>('completed_at')),
      failureCode: row.readNullable<String>('failure_code'),
      revision: row.readNullable<int>('revision') ?? 0,
      nextSequence: row.readNullable<int>('next_sequence') ?? 0,
      remainingRequests: row.readNullable<int>('remaining_requests') ?? 0,
      remainingAutonomousPlans:
          row.readNullable<int>('remaining_autonomous_plans') ?? 0,
      pauseReason: row.readNullable<String>('pause_reason'),
      taskSummary: _decodeMap(row.readNullable<String>('task_summary_json')),
      taskSummaryVersion: row.readNullable<int>('task_summary_version') ?? 0,
    );
  }

  AiAgentStep _stepFromRow(QueryRow row) {
    return AiAgentStep(
      id: row.read<String>('id'),
      runId: row.read<String>('run_id'),
      stepKey: row.readNullable<String>('local_step_key'),
      stepOrder: row.readNullable<int>('step_order'),
      toolName: row.read<String>('tool_name'),
      arguments: _decodeMap(row.readNullable<String>('arguments_json')),
      result: _decodeMap(row.readNullable<String>('result_json')),
      visibility: row.readNullable<String>('result_visibility') ?? 'model',
      status: AiAgentStepStatus.fromStorage(
        row.readNullable<String>('status'),
      ),
      planId: row.readNullable<String>('plan_id'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
    );
  }

  static Map<String, Object?> _decodeMap(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map.unmodifiable({
          for (final entry in decoded.entries)
            entry.key.toString(): entry.value,
        });
      }
    } catch (_) {}
    return const {};
  }

  static DateTime? _nullableDate(int? epoch) => epoch == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true);
}

class _AgentStoreRollback implements Exception {
  const _AgentStoreRollback();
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
