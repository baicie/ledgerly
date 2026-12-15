import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_run.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/turn_intent.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late AppDatabase db;
  late AiAgentRunStore runs;
  late AiActionPlanStore plans;
  late ChatRepository chats;
  late AiAuditStore audits;
  var now = DateTime.utc(2026, 12, 11, 10);
  var sequence = 0;

  setUp(() {
    now = DateTime.utc(2026, 12, 11, 10);
    sequence = 0;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    runs = AiAgentRunStore(
      db,
      idGenerator: () => 'run-${++sequence}',
      clock: () => now,
    );
    plans = AiActionPlanStore(
      db,
      idGenerator: () => 'plan-${++sequence}',
      clock: () => now,
    );
    chats = ChatRepository(
      db,
      idGenerator: () => 'conversation-${++sequence}',
      clock: () => now,
    );
    audits = AiAuditStore(
      db,
      idGenerator: () => 'audit-${++sequence}',
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<AiAgentRun> startRun({
    String conversationId = 'conversation-1',
    String bookId = 'book-a',
    String userMessageId = 'message-1',
    int remainingRequests = 4,
    int remainingAutonomousPlans = 2,
  }) {
    return runs.start(
      conversationId: conversationId,
      bookId: bookId,
      userMessageId: userMessageId,
      reasoningLevel: AiReasoningLevel.balanced,
      executionMode: AiChatExecutionMode.confirm.name,
      memoryMode: AiMemoryMode.off.name,
      intent: TurnIntentKind.write,
      remainingRequests: remainingRequests,
      remainingAutonomousPlans: remainingAutonomousPlans,
      taskSummary: const {'question': '把本月外卖改为餐饮'},
    );
  }

  Future<AiActionPlan> createAccountPlan({
    String conversationId = 'conversation-1',
    String bookId = 'book-a',
    String name = '钱包',
    String? userMessageId,
    String? runId,
    String? stepKey,
  }) {
    return plans.createRawPlan(
      conversationId: conversationId,
      bookId: bookId,
      type: AiActionType.createAccount,
      summary: '新建账户 $name',
      dataOperations: [
        AiDataOperation(
          entity: AiDataEntity.account,
          mutation: AiDataMutation.create,
          summary: '新建账户 $name',
          after: {'name': name, 'type': 'asset'},
        ),
      ],
      userMessageId: userMessageId,
      runId: runId,
      stepKey: stepKey,
    );
  }

  test('new database has checkpoint columns and idempotent unique indexes',
      () async {
    final runColumns =
        await db.customSelect("PRAGMA table_info('ai_agent_runs')").get();
    final stepColumns = await db
        .customSelect("PRAGMA table_info('ai_tool_observations')")
        .get();
    final planColumns =
        await db.customSelect("PRAGMA table_info('ai_action_plans')").get();
    final indexes = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'index'",
        )
        .get();

    expect(
      runColumns.map((row) => row.read<String>('name')),
      containsAll([
        'revision',
        'next_sequence',
        'remaining_requests',
        'remaining_autonomous_plans',
        'pause_reason',
        'task_summary_json',
        'task_summary_version',
      ]),
    );
    expect(
      stepColumns.map((row) => row.read<String>('name')),
      containsAll([
        'local_step_key',
        'step_order',
        'status',
        'plan_id',
      ]),
    );
    expect(
      planColumns.map((row) => row.read<String>('name')),
      containsAll(['user_message_id', 'semantic_key']),
    );
    expect(
      indexes.map((row) => row.read<String>('name')),
      containsAll([
        'idx_ai_tool_observation_run_step_key',
        'idx_ai_tool_observation_run_step_order',
        'idx_ai_plan_turn_semantic',
      ]),
    );

    final run = await startRun(remainingRequests: 2);
    await runs.reserveStep(
      runId: run.id,
      stepKey: 'unique-step',
      toolName: 'list_transactions',
    );
    await expectLater(
      db.customStatement(
        '''
INSERT INTO ai_tool_observations
  (id, run_id, tool_name, arguments_json, result_json, result_visibility,
   created_at, local_step_key, step_order, status)
VALUES ('duplicate-step', ?, 'list_transactions', '{}', '{}', 'model', 1,
        'unique-step', NULL, 'completed')
''',
        [run.id],
      ),
      throwsA(isA<SqliteException>()),
    );

    Future<void> insertRawPlan(
        String id, String userMessageId, String key, String status) {
      return db.customStatement(
        '''
INSERT INTO ai_action_plans (
  id, conversation_id, book_id, action_type, status, revision, summary,
  plan_json, base_snapshot_json, created_at, expires_at,
  user_message_id, semantic_key
) VALUES (?, 'conversation-1', 'book-a', 'create_account', ?, 0, 'raw',
          '{}', '[]', 0, 9999999999999, ?, ?)
''',
        [id, status, userMessageId, key],
      );
    }

    await insertRawPlan(
        'raw-plan-1', 'message-1', 'semantic-a', 'awaitingConfirmation');
    await expectLater(
      insertRawPlan(
          'raw-plan-2', 'message-1', 'semantic-a', 'awaitingConfirmation'),
      throwsA(isA<SqliteException>()),
    );
    await insertRawPlan(
        'raw-plan-3', 'message-2', 'semantic-a', 'awaitingConfirmation');
    await db.customStatement(
      "UPDATE ai_action_plans SET status = 'stale' WHERE id = 'raw-plan-1'",
    );
    await insertRawPlan(
        'raw-plan-4', 'message-1', 'semantic-a', 'awaitingConfirmation');
  });

  test('v16 upgrade keeps legacy rows readable and blocks auto resume',
      () async {
    final underlying = sqlite3.openInMemory();
    underlying.execute('''
CREATE TABLE ai_agent_runs (
  id TEXT NOT NULL PRIMARY KEY,
  conversation_id TEXT NOT NULL,
  book_id TEXT NOT NULL,
  user_message_id TEXT NOT NULL,
  reasoning_level TEXT NOT NULL,
  execution_mode TEXT NOT NULL,
  memory_mode TEXT NOT NULL,
  intent TEXT NOT NULL,
  status TEXT NOT NULL,
  tool_rounds INTEGER NOT NULL DEFAULT 0,
  started_at INTEGER NOT NULL,
  completed_at INTEGER,
  failure_code TEXT
);
''');
    underlying.execute('''
CREATE TABLE ai_tool_observations (
  id TEXT NOT NULL PRIMARY KEY,
  run_id TEXT NOT NULL,
  tool_name TEXT NOT NULL,
  arguments_json TEXT NOT NULL,
  result_json TEXT NOT NULL,
  result_visibility TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''');
    underlying.execute('''
CREATE TABLE ai_action_plans (
  id TEXT NOT NULL PRIMARY KEY,
  conversation_id TEXT NOT NULL,
  book_id TEXT NOT NULL,
  action_type TEXT NOT NULL,
  status TEXT NOT NULL,
  revision INTEGER NOT NULL DEFAULT 0,
  summary TEXT NOT NULL,
  plan_json TEXT NOT NULL,
  base_snapshot_json TEXT NOT NULL,
  error_message TEXT,
  execution_id TEXT,
  execution_started_at INTEGER,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  applied_at INTEGER
);
''');
    final createdAt = DateTime.utc(2026, 12, 10, 9).millisecondsSinceEpoch;
    final expiresAt = DateTime.utc(2099).millisecondsSinceEpoch;
    underlying.execute(
      '''
INSERT INTO ai_agent_runs
  (id, conversation_id, book_id, user_message_id, reasoning_level,
   execution_mode, memory_mode, intent, status, tool_rounds, started_at,
   completed_at, failure_code)
VALUES ('legacy-run', 'legacy-conversation', 'book-a', 'legacy-message',
        'balanced', 'confirm', 'off', 'write', 'running', 2, ?, NULL, NULL)
''',
      [createdAt],
    );
    underlying.execute(
      '''
INSERT INTO ai_tool_observations
  (id, run_id, tool_name, arguments_json, result_json, result_visibility,
   created_at)
VALUES ('legacy-observation', 'legacy-run', 'list_transactions', '{}',
        '{"count":0}', 'model', ?)
''',
      [createdAt + 1],
    );
    final legacyPlanJson = jsonEncode({
      'id': 'legacy-plan',
      'book_id': 'book-a',
      'conversation_id': 'legacy-conversation',
      'action_type': 'create_account',
      'summary': '旧计划',
      'operations': const [],
      'data_operations': [
        {
          'entity': 'account',
          'mutation': 'create',
          'summary': '旧账户',
          'after': {'name': '旧账户', 'type': 'asset'},
        },
      ],
      'status': 'awaitingConfirmation',
      'revision': 0,
      'created_at': DateTime.utc(2026, 12, 10, 9).toIso8601String(),
      'expires_at': DateTime.utc(2099).toIso8601String(),
    });
    underlying.execute(
      '''
INSERT INTO ai_action_plans (
  id, conversation_id, book_id, action_type, status, revision, summary,
  plan_json, base_snapshot_json, created_at, expires_at
) VALUES ('legacy-plan', 'legacy-conversation', 'book-a', 'create_account',
          'awaitingConfirmation', 0, '旧计划', ?, '[]', ?, ?)
''',
      [legacyPlanJson, createdAt, expiresAt],
    );
    underlying.execute('PRAGMA user_version = 16;');

    final migrated = AppDatabase.forTesting(NativeDatabase.opened(underlying));
    addTearDown(migrated.close);
    final migratedRuns = AiAgentRunStore(migrated, clock: () => now);
    final migratedPlans = AiActionPlanStore(migrated, clock: () => now);

    final recent = await migratedRuns.recentRuns(bookId: 'book-a');
    expect(recent, hasLength(1));
    final legacy = recent.single;
    expect(legacy.id, 'legacy-run');
    expect(legacy.toolRounds, 2);
    expect(legacy.status, AiAgentRunStatus.running);
    expect(legacy.revision, 0);
    expect(legacy.nextSequence, 0);
    expect(legacy.remainingRequests, 0);
    expect(legacy.remainingAutonomousPlans, 0);
    expect(legacy.pauseReason, isNull);
    expect(legacy.taskSummary, isEmpty);
    expect(legacy.taskSummaryVersion, 0);
    expect(legacy.isLegacyCheckpoint, isTrue);
    expect(legacy.isResumable, isFalse);

    final steps = await migratedRuns.stepsForRun('legacy-run');
    expect(steps, hasLength(1));
    expect(steps.single.stepKey, isNull);
    expect(steps.single.stepOrder, isNull);
    expect(steps.single.status, AiAgentStepStatus.completed);
    expect(steps.single.planId, isNull);
    expect(steps.single.result['count'], 0);

    final legacyPlan = await migratedPlans.get(
      'legacy-plan',
      bookId: 'book-a',
    );
    expect(legacyPlan, isNotNull);
    expect(legacyPlan!.status, AiActionPlanStatus.awaitingConfirmation);

    expect(
      await migratedRuns.reserveStep(
        runId: 'legacy-run',
        stepKey: 'new-step',
        toolName: 'list_transactions',
      ),
      isNull,
    );
    expect(
      await migratedRuns.reserveAutonomousPlan(runId: 'legacy-run'),
      isFalse,
    );
    expect(
      await migratedRuns.updateCheckpoint(
        runId: 'legacy-run',
        expectedRevision: 0,
        status: AiAgentRunStatus.paused,
      ),
      isFalse,
    );
    expect(await migratedRuns.resumableRuns(bookId: 'book-a'), isEmpty);

    final freshRun = await migratedRuns.start(
      conversationId: 'legacy-conversation',
      bookId: 'book-a',
      userMessageId: 'new-message',
      reasoningLevel: AiReasoningLevel.balanced,
      executionMode: 'confirm',
      memoryMode: 'off',
      intent: TurnIntentKind.write,
      remainingRequests: 1,
    );
    expect(freshRun.hasCheckpoint, isTrue);
    expect(
      await migratedRuns.reserveStep(
        runId: freshRun.id,
        stepKey: 'fresh-step',
        toolName: 'list_transactions',
      ),
      isNotNull,
    );
  });

  test('step reservation reserves budget atomically and replays by step key',
      () async {
    final run = await startRun(remainingRequests: 1);
    final reservations = await Future.wait([
      runs.reserveStep(
        runId: run.id,
        stepKey: 'step-a',
        toolName: 'list_transactions',
      ),
      runs.reserveStep(
        runId: run.id,
        stepKey: 'step-b',
        toolName: 'list_categories',
      ),
    ]);
    final created = reservations.whereType<AiAgentStepReservation>().toList();
    expect(created, hasLength(1));
    expect(created.single.created, isTrue);
    expect(reservations.where((value) => value == null), hasLength(1));

    final afterFirst = (await runs.loadRun(run.id))!;
    expect(afterFirst.remainingRequests, 0);
    expect(afterFirst.toolRounds, 1);
    expect(afterFirst.nextSequence, 2);
    expect(afterFirst.revision, 1);
    expect(await runs.stepsForRun(run.id), hasLength(1));

    final reservedStep = created.single.step;
    final replay = await runs.reserveStep(
      runId: run.id,
      stepKey: reservedStep.stepKey!,
      toolName: 'ignored_on_replay',
    );
    expect(replay, isNotNull);
    expect(replay!.created, isFalse);
    expect(replay.step.id, reservedStep.id);
    expect(replay.step.stepOrder, reservedStep.stepOrder);

    final afterReplay = (await runs.loadRun(run.id))!;
    expect(afterReplay.remainingRequests, 0);
    expect(afterReplay.toolRounds, 1);
    expect(afterReplay.nextSequence, 2);
    expect(afterReplay.revision, 1);
    expect(await runs.stepsForRun(run.id), hasLength(1));

    final secondRun = await startRun(
      userMessageId: 'message-2',
      remainingRequests: 2,
    );
    final first = await runs.reserveStep(
      runId: secondRun.id,
      stepKey: 'local-step-1',
      toolName: 'list_transactions',
      arguments: const {'limit': 10},
    );
    final replayAgain = await runs.reserveStep(
      runId: secondRun.id,
      stepKey: 'local-step-1',
      toolName: 'list_transactions',
    );
    expect(first!.created, isTrue);
    expect(first.step.stepOrder, 1);
    expect(replayAgain!.created, isFalse);
    expect(replayAgain.step.id, first.step.id);

    await runs.recordObservation(
      runId: secondRun.id,
      stepKey: 'local-step-1',
      observation: const ChatToolObservation(
        tool: 'list_transactions',
        arguments: {'limit': 10},
        result: {'count': 3},
      ),
    );
    final second = await runs.reserveStep(
      runId: secondRun.id,
      stepKey: 'local-step-2',
      toolName: 'list_categories',
    );
    expect(second!.created, isTrue);
    expect(second.step.stepOrder, 2);
    await runs.recordObservation(
      runId: secondRun.id,
      stepKey: 'local-step-2',
      status: AiAgentStepStatus.failed.name,
      observation: const ChatToolObservation(
        tool: 'list_categories',
        arguments: {},
        result: {'error': 'timeout'},
      ),
    );

    final storedSteps = await runs.stepsForRun(secondRun.id);
    expect(storedSteps, hasLength(2));
    expect(storedSteps.first.result['count'], 3);
    expect(storedSteps.first.status, AiAgentStepStatus.completed);
    expect(storedSteps.last.result['error'], 'timeout');
    expect(storedSteps.last.status, AiAgentStepStatus.failed);
    expect(
        await runs.updateStepStatus(
          runId: secondRun.id,
          stepKey: 'local-step-2',
          status: AiAgentStepStatus.awaitingConfirmation,
        ),
        isTrue);
    expect(
      (await runs.step(runId: secondRun.id, stepKey: 'local-step-2'))!.status,
      AiAgentStepStatus.awaitingConfirmation,
    );
  });

  test('run revisions guard autonomous budget and checkpoint transitions',
      () async {
    final run = await startRun(
      remainingRequests: 4,
      remainingAutonomousPlans: 1,
    );
    final budgets = await Future.wait([
      runs.reserveAutonomousPlan(runId: run.id),
      runs.reserveAutonomousPlan(runId: run.id),
    ]);
    expect(budgets.where((allowed) => allowed), hasLength(1));
    final afterBudget = (await runs.loadRun(run.id))!;
    expect(afterBudget.remainingAutonomousPlans, 0);
    expect(afterBudget.revision, 1);

    expect(
      await runs.updateCheckpoint(
        runId: run.id,
        expectedRevision: afterBudget.revision - 1,
        status: AiAgentRunStatus.paused,
        pauseReason: 'user_stop',
      ),
      isFalse,
    );
    expect(
      await runs.updateCheckpoint(
        runId: run.id,
        expectedRevision: afterBudget.revision,
        status: AiAgentRunStatus.paused,
        pauseReason: 'user_stop',
        taskSummary: const {'next': '查询餐饮预算'},
      ),
      isTrue,
    );
    final paused = (await runs.loadRun(run.id))!;
    expect(paused.status, AiAgentRunStatus.paused);
    expect(paused.pauseReason, 'user_stop');
    expect(paused.taskSummary['next'], '查询餐饮预算');
    expect(paused.taskSummaryVersion, 1);
    expect(paused.revision, 2);
    expect(
      await runs.reserveStep(
        runId: run.id,
        stepKey: 'while-paused',
        toolName: 'list_transactions',
      ),
      isNull,
    );
    expect(
      await runs.updateCheckpoint(
        runId: run.id,
        expectedRevision: paused.revision,
        status: AiAgentRunStatus.running,
        clearPauseReason: true,
        remainingAutonomousPlans: 2,
      ),
      isTrue,
    );
    final resumed = (await runs.loadRun(run.id))!;
    expect(resumed.status, AiAgentRunStatus.running);
    expect(resumed.pauseReason, isNull);
    expect(resumed.remainingAutonomousPlans, 2);
    expect(resumed.revision, 3);
    expect(
      (await runs.activeRunForConversation(
        conversationId: run.conversationId,
        bookId: run.bookId,
      ))!
          .id,
      run.id,
    );

    await runs.complete(run.id);
    final completed = (await runs.loadRun(run.id))!;
    expect(completed.status, AiAgentRunStatus.completed);
    expect(completed.isResumable, isFalse);
    expect(
      await runs.runForUserMessage(
        bookId: run.bookId,
        userMessageId: run.userMessageId,
      ),
      isNotNull,
    );
    expect(await runs.resumableRuns(bookId: run.bookId), isEmpty);
  });

  test('plan generation binds the local step and plan table wins on recovery',
      () async {
    final run = await startRun(remainingRequests: 5);
    final reserved = await runs.reserveStep(
      runId: run.id,
      stepKey: 'prepare-step',
      toolName: 'prepare_account_create',
    );
    final plan = await plans.withTurnScope(
      userMessageId: run.userMessageId,
      runId: run.id,
      stepKey: 'prepare-step',
      action: () => createAccountPlan(name: '钱包'),
    );
    final boundStep = (await runs.step(
      runId: run.id,
      stepKey: 'prepare-step',
    ))!;
    expect(boundStep.planId, plan.id);
    expect(reserved!.created, isTrue);
    expect(
      (await plans.getBoundPlanForStep(
        runId: run.id,
        stepKey: 'prepare-step',
        bookId: run.bookId,
      ))!
          .id,
      plan.id,
    );

    await runs.recordObservation(
      runId: run.id,
      stepKey: 'prepare-step',
      observation: ChatToolObservation(
        tool: 'prepare_account_create',
        arguments: const {},
        result: {'status': 'awaiting_confirmation'},
      ),
      status: AiAgentStepStatus.failed.name,
    );
    var outcome = (await runs.stepOutcome(
      runId: run.id,
      stepKey: 'prepare-step',
    ))!;
    expect(outcome.planStatus, AiActionPlanStatus.awaitingConfirmation);
    expect(
        outcome.effectiveStatus, AiActionPlanStatus.awaitingConfirmation.name);

    expect(
      await plans.markExecuting(
        plan.id,
        bookId: run.bookId,
        executionId: 'exec-1',
        expectedRevision: plan.revision,
      ),
      isTrue,
    );
    await plans.markApplied(
      plan.id,
      bookId: run.bookId,
      executionId: 'exec-1',
    );
    outcome = (await runs.stepOutcome(
      runId: run.id,
      stepKey: 'prepare-step',
    ))!;
    expect(outcome.planStatus, AiActionPlanStatus.applied);
    expect(outcome.planApplied, isTrue);
    expect(outcome.effectiveStatus, AiActionPlanStatus.applied.name);
    expect(outcome.planExecutionId, 'exec-1');

    final replay = await plans.createRawPlan(
      conversationId: run.conversationId,
      bookId: run.bookId,
      type: AiActionType.createAccount,
      summary: '另一份计划',
      dataOperations: [
        AiDataOperation(
          entity: AiDataEntity.account,
          mutation: AiDataMutation.create,
          summary: '另一份计划',
          after: const {'name': '别的账户', 'type': 'asset'},
        ),
      ],
      runId: run.id,
      stepKey: 'prepare-step',
    );
    expect(replay.id, plan.id);

    final secondRun = await runs.start(
      conversationId: run.conversationId,
      bookId: run.bookId,
      userMessageId: 'message-2',
      reasoningLevel: AiReasoningLevel.balanced,
      executionMode: AiChatExecutionMode.confirm.name,
      memoryMode: AiMemoryMode.off.name,
      intent: TurnIntentKind.write,
      remainingRequests: 3,
    );
    final secondReserved = await runs.reserveStep(
      runId: secondRun.id,
      stepKey: 'bind-step',
      toolName: 'prepare_account_create',
    );
    final secondPlan = await createAccountPlan(
      userMessageId: secondRun.userMessageId,
      name: '储蓄',
    );
    expect(
      await runs.bindStepPlan(
        runId: secondRun.id,
        stepKey: 'bind-step',
        planId: secondPlan.id,
        expectedRevision: secondReserved!.run.revision - 1,
      ),
      isFalse,
    );
    expect(
      await runs.bindStepPlan(
        runId: secondRun.id,
        stepKey: 'bind-step',
        planId: secondPlan.id,
        expectedRevision: secondReserved.run.revision,
      ),
      isTrue,
    );
    final boundRevision = (await runs.loadRun(secondRun.id))!.revision;
    expect(
      await runs.bindStepPlan(
        runId: secondRun.id,
        stepKey: 'bind-step',
        planId: secondPlan.id,
      ),
      isTrue,
    );
    expect((await runs.loadRun(secondRun.id))!.revision, boundRevision);
    expect(
      await runs.bindStepPlan(
        runId: secondRun.id,
        stepKey: 'bind-step',
        planId: plan.id,
      ),
      isFalse,
    );
    final foreignPlan = await createAccountPlan(
      bookId: 'book-b',
      conversationId: run.conversationId,
      userMessageId: secondRun.userMessageId,
      name: '外部账户',
    );
    expect(
      await runs.bindStepPlan(
        runId: secondRun.id,
        stepKey: 'bind-step',
        planId: foreignPlan.id,
      ),
      isFalse,
    );
  });

  test('semantic duplicates dedupe per user message and normalize changes',
      () async {
    final first = await createAccountPlan(
      userMessageId: 'message-1',
      name: '咖啡',
    );
    final duplicate = await createAccountPlan(
      userMessageId: 'message-1',
      name: '咖啡',
    );
    final anotherRequest = await createAccountPlan(
      userMessageId: 'message-2',
      name: '咖啡',
    );
    expect(duplicate.id, first.id);
    expect(anotherRequest.id, isNot(first.id));
    expect(
      await plans.listForConversation(
        'conversation-1',
        bookId: 'book-a',
      ),
      hasLength(2),
    );

    expect(
      await plans.markExecuting(
        first.id,
        bookId: 'book-a',
        executionId: 'exec-1',
        expectedRevision: first.revision,
      ),
      isTrue,
    );
    await plans.markApplied(
      first.id,
      bookId: 'book-a',
      executionId: 'exec-1',
    );
    final replayedApplied = await createAccountPlan(
      userMessageId: 'message-1',
      name: '咖啡',
    );
    expect(replayedApplied.id, first.id);
    expect(replayedApplied.status, AiActionPlanStatus.applied);

    AiTransactionSnapshot snapshot(
        {int version = 1, String description = '旧'}) {
      return AiTransactionSnapshot(
        occurredAt: DateTime.utc(2026, 12, 10, 12),
        amountMinor: BigInt.from(3800 + version),
        description: description,
        kind: TransactionSummaryKind.expense,
      );
    }

    AiTransactionOperation operation({
      int baseVersion = 1,
      AiTransactionPatch? patch,
    }) {
      return AiTransactionOperation(
        transactionId: 'transaction-1',
        baseVersion: baseVersion,
        before: snapshot(version: baseVersion),
        patch: patch ??
            const AiTransactionPatch(
              description: PatchValue<String?>.present('餐饮'),
            ),
      );
    }

    final updateOne = await plans.createRawPlan(
      conversationId: 'conversation-1',
      bookId: 'book-a',
      type: AiActionType.updateTransaction,
      summary: '改描述',
      operations: [operation(baseVersion: 1)],
      userMessageId: 'message-3',
    );
    final updateTwo = await plans.createRawPlan(
      conversationId: 'conversation-1',
      bookId: 'book-a',
      type: AiActionType.updateTransaction,
      summary: '再次改描述',
      operations: [operation(baseVersion: 2)],
      userMessageId: 'message-3',
    );
    expect(updateTwo.id, updateOne.id);

    final differentChange = await plans.createRawPlan(
      conversationId: 'conversation-1',
      bookId: 'book-a',
      type: AiActionType.updateTransaction,
      summary: '改金额',
      operations: [
        operation(
          patch: AiTransactionPatch(
            description: const PatchValue<String?>.present('餐饮'),
            amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
          ),
        ),
      ],
      userMessageId: 'message-3',
    );
    expect(differentChange.id, isNot(updateOne.id));

    await plans.markStale(updateOne.id, bookId: 'book-a');
    final afterStale = await plans.createRawPlan(
      conversationId: 'conversation-1',
      bookId: 'book-a',
      type: AiActionType.updateTransaction,
      summary: '重新预览',
      operations: [operation(baseVersion: 3)],
      userMessageId: 'message-3',
    );
    expect(afterStale.id, isNot(updateOne.id));

    final expiring = await createAccountPlan(
      userMessageId: 'message-4',
      name: '交通',
    );
    now = now.add(const Duration(minutes: 11));
    final afterExpiry = await createAccountPlan(
      userMessageId: 'message-4',
      name: '交通',
    );
    expect(afterExpiry.id, isNot(expiring.id));
    expect(
      (await plans.get(expiring.id, bookId: 'book-a'))!.status,
      AiActionPlanStatus.expired,
    );

    final scopedFirst = await plans.withTurnScope(
      userMessageId: 'message-5',
      action: () => createAccountPlan(name: '范围'),
    );
    final scopedSecond = await plans.withTurnScope(
      userMessageId: 'message-5',
      action: () => createAccountPlan(name: '范围'),
    );
    expect(scopedSecond.id, scopedFirst.id);
    final scopedOtherRequest = await createAccountPlan(
      userMessageId: 'message-6',
      name: '范围',
    );
    expect(scopedOtherRequest.id, isNot(scopedFirst.id));
  });

  test('deleting a conversation or clearing a book removes runs and steps',
      () async {
    final first = await chats.createConversation(bookId: 'book-a', title: '一');
    final second = await chats.createConversation(bookId: 'book-a', title: '二');
    final other = await chats.createConversation(bookId: 'book-b', title: '三');

    Future<void> seedConversation(
      ChatConversation conversation,
      String userMessageId,
    ) async {
      final run = await runs.start(
        conversationId: conversation.id,
        bookId: conversation.bookId,
        userMessageId: userMessageId,
        reasoningLevel: AiReasoningLevel.balanced,
        executionMode: AiChatExecutionMode.confirm.name,
        memoryMode: AiMemoryMode.off.name,
        intent: TurnIntentKind.write,
        remainingRequests: 3,
      );
      await runs.reserveStep(
        runId: run.id,
        stepKey: 'step-1',
        toolName: 'list_transactions',
      );
      await createAccountPlan(
        conversationId: conversation.id,
        bookId: conversation.bookId,
        userMessageId: userMessageId,
        name: '账户-${conversation.id}',
      );
      await audits.record(
        bookId: conversation.bookId,
        conversationId: conversation.id,
        actor: 'agent',
        executionMode: 'confirm',
        risk: 'medium',
        entity: const [],
        result: 'agent_final',
        autonomous: false,
      );
    }

    await seedConversation(first, 'message-first');
    await seedConversation(second, 'message-second');
    await seedConversation(other, 'message-other');

    await chats.deleteConversation(
      conversationId: first.id,
      bookId: first.bookId,
    );
    expect(await _conversationRuns(db, first.id), 0);
    expect(await _conversationSteps(db, first.id), 0);
    expect(await _conversationPlans(db, first.id), 0);
    expect(await _conversationRuns(db, second.id), 1);
    expect(await _conversationSteps(db, second.id), 1);
    expect(await _conversationPlans(db, second.id), 1);
    expect(await _conversationRuns(db, other.id), 1);
    expect(await _auditCount(db), 3);

    await chats.clearBook('book-a');
    expect(await _conversationRuns(db, second.id), 0);
    expect(await _conversationSteps(db, second.id), 0);
    expect(await _conversationPlans(db, second.id), 0);
    expect(await _conversationRuns(db, other.id), 1);
    expect(await _conversationSteps(db, other.id), 1);
    expect(await _conversationPlans(db, other.id), 1);
    expect(await _auditCount(db), 3);
  });
}

Future<int> _count(
  AppDatabase db,
  String sql,
  List<Object?> arguments,
) async {
  final row = await db.customSelect(
    sql,
    variables: [
      for (final argument in arguments)
        if (argument is int)
          Variable<int>(argument)
        else
          Variable<String>(argument! as String),
    ],
    readsFrom: {},
  ).getSingle();
  return row.read<int>('count');
}

Future<int> _conversationRuns(AppDatabase db, String conversationId) {
  return _count(
    db,
    'SELECT COUNT(*) AS count FROM ai_agent_runs WHERE conversation_id = ?',
    [conversationId],
  );
}

Future<int> _conversationSteps(AppDatabase db, String conversationId) {
  return _count(
    db,
    '''
SELECT COUNT(*) AS count FROM ai_tool_observations
WHERE run_id IN (
  SELECT id FROM ai_agent_runs WHERE conversation_id = ?
)
''',
    [conversationId],
  );
}

Future<int> _conversationPlans(AppDatabase db, String conversationId) {
  return _count(
    db,
    'SELECT COUNT(*) AS count FROM ai_action_plans WHERE conversation_id = ?',
    [conversationId],
  );
}

Future<int> _auditCount(AppDatabase db) {
  return _count(db, 'SELECT COUNT(*) AS count FROM ai_audit_events', const []);
}
