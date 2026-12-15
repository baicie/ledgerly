import 'dart:convert';
import 'dart:async';
import 'dart:math' as math;

import '../ai_models.dart';
import '../chat_client.dart';
import '../agent/agent_loop.dart';
import '../agent/agent_memory.dart';
import '../agent/agent_policy.dart';
import '../agent/reasoning_level.dart';
import '../agent/agent_run.dart';
import 'action_executor.dart' show AiActionPreflightResult;
import 'action_plan.dart';
import 'chat_context_builder.dart';
import 'chat_models.dart';
import 'chat_parser.dart';
import 'chat_prompt.dart';
import 'chat_repository.dart';
import 'chat_tool_registry.dart';
import 'tool_batch_scheduler.dart';
import 'tool_protocol.dart' hide ToolCall;
import 'turn_intent.dart';

typedef AiAutoPlanExecutor = Future<AiActionPlan> Function(AiActionPlan plan);

class ChatRunStoppedException extends ChatException {
  const ChatRunStoppedException({
    String message = '已停止当前任务。',
    String? conversationId,
  }) : super(message, conversationId: conversationId);
}

class ChatService {
  ChatService({
    required ChatRepository chatRepository,
    required AiChatClient chatClient,
    required ChatToolRegistry toolRegistry,
    ChatContextBuilder? contextBuilder,
    this.maxToolRounds = defaultChatToolRounds,
    this.autoExecutePlan,
    this.memoryStore,
    this.runStore,
    this.auditStore,
    this.maxModelRequests,
    this.latestSettings,
    this.isAppLocked,
    this.currentBookId,
    DateTime Function()? clock,
  })  : _chats = chatRepository,
        _chatClient = chatClient,
        _tools = toolRegistry,
        _contextBuilder = contextBuilder ?? ChatContextBuilder(),
        _clock = clock ?? DateTime.now;

  final ChatRepository _chats;
  final AiChatClient _chatClient;
  final ChatToolRegistry _tools;
  final ChatContextBuilder _contextBuilder;
  final int maxToolRounds;
  final AiAutoPlanExecutor? autoExecutePlan;
  final AiMemoryStore? memoryStore;
  final AiAgentRunStore? runStore;
  final AiAuditStore? auditStore;
  final int? maxModelRequests;

  /// Optional live settings for rechecking autonomous permission at dispatch.
  final AiSettings Function()? latestSettings;
  final bool Function()? isAppLocked;
  final String? Function()? currentBookId;
  final DateTime Function() _clock;
  int _localRunSequence = 0;
  final ToolBatchScheduler _batchScheduler = ToolBatchScheduler();
  static final Map<String, Future<ChatTurnResult?>> _continuations = {};
  static final Set<String> _activeRuns = {};

  Future<ChatTurnResult?> resumeRun({
    required String bookId,
    required String runId,
    required AiSettings settings,
    ChatPageContext? pageContext,
    RunEventSink? onEvent,
    RunStopSignal? stopSignal,
  }) async {
    final store = runStore;
    if (store == null) throw const ChatException('运行记录尚未配置。');
    final run = await store.loadRun(runId);
    if (run == null || run.bookId != bookId || !run.isResumable) {
      throw const ChatException('任务不存在、已完成或不可恢复。');
    }
    final messages = await _chats.messages(run.conversationId);
    final source = messages.where((message) => message.id == run.userMessageId);
    final question = source.isEmpty ? '' : source.first.content.trim();
    if (question.isEmpty) throw const ChatException('没有找到原任务问题。');
    if (!_activeRuns.add(runId)) {
      throw const ChatException('该任务正在恢复，请勿重复操作。');
    }
    try {
      return await sendMessage(
        bookId: bookId,
        text: question,
        settings: settings,
        conversationId: run.conversationId,
        pageContext: pageContext,
        onEvent: onEvent,
        stopSignal: stopSignal,
        resumeRunId: runId,
      );
    } finally {
      _activeRuns.remove(runId);
    }
  }

  Future<ChatTurnResult?> continueAfterConfirmation({
    required String bookId,
    required String planId,
    required AiSettings settings,
    ChatPageContext? pageContext,
    RunEventSink? onEvent,
    RunStopSignal? stopSignal,
  }) {
    final key = '$bookId|$planId';
    final existing = _continuations[key];
    if (existing != null) return existing;
    late final Future<ChatTurnResult?> future;
    future = _continueAfterConfirmation(
      bookId: bookId,
      planId: planId,
      settings: settings,
      pageContext: pageContext,
      onEvent: onEvent,
      stopSignal: stopSignal,
    ).whenComplete(() {
      if (identical(_continuations[key], future)) {
        _continuations.remove(key);
      }
    });
    _continuations[key] = future;
    return future;
  }

  Future<ChatTurnResult?> _continueAfterConfirmation({
    required String bookId,
    required String planId,
    required AiSettings settings,
    ChatPageContext? pageContext,
    RunEventSink? onEvent,
    RunStopSignal? stopSignal,
  }) async {
    final plans = _tools.planStore;
    if (plans == null || runStore == null) {
      throw const ChatException('计划或运行记录尚未配置。');
    }
    final plan = await plans.get(planId, bookId: bookId);
    if (plan == null) throw const ChatException('修改计划不存在或不属于当前账本。');
    if (plan.status != AiActionPlanStatus.applied &&
        plan.status != AiActionPlanStatus.cancelled) {
      throw const ChatException('修改计划尚未成功执行，不能继续后续查询。');
    }
    final origin = await plans.originForPlan(planId, bookId: bookId);
    final run = origin?.runId == null
        ? (origin?.userMessageId == null
            ? null
            : await runStore!.runForUserMessage(
                bookId: bookId,
                userMessageId: origin!.userMessageId!,
              ))
        : await runStore!.loadRun(origin!.runId!);
    if (run == null || run.bookId != bookId) {
      throw const ChatException('没有找到与该计划绑定的原任务。');
    }
    if (run.conversationId != plan.conversationId) {
      throw const ChatException('修改计划与原任务不属于同一会话。');
    }
    if (run.status == AiAgentRunStatus.completed) return null;
    var question = '';
    final messages = await _chats.messages(run.conversationId);
    for (final message in messages) {
      if (message.id == run.userMessageId) question = message.content.trim();
    }
    if (question.isEmpty) throw const ChatException('没有找到原任务问题。');
    if (!_activeRuns.add(run.id)) {
      throw const ChatException('该任务正在恢复，请勿重复操作。');
    }
    try {
      return await sendMessage(
        bookId: bookId,
        text: question,
        settings: settings,
        conversationId: run.conversationId,
        pageContext: pageContext,
        onEvent: onEvent,
        stopSignal: stopSignal,
        resumeRunId: run.id,
        confirmedPlanId: planId,
      );
    } finally {
      _activeRuns.remove(run.id);
    }
  }

  Future<ChatTurnResult> sendMessage({
    required String bookId,
    required String text,
    required AiSettings settings,
    String? conversationId,
    ChatPageContext? pageContext,
    RunEventSink? onEvent,
    RunStopSignal? stopSignal,
    String? resumeRunId,
    String? confirmedPlanId,
  }) async {
    final question = text.trim();
    if (question.isEmpty) {
      throw const ChatException('请输入问题。');
    }
    if (question.length > 4000) {
      throw const ChatException('问题过长，请精简后再发送。');
    }
    if (!settings.isConfigured) {
      throw const ChatException('请先配置模型和 API Key。');
    }
    if (bookId != _tools.bookId) {
      throw const ChatException('账本上下文不匹配，请重新打开对话。');
    }

    final existingConversation = conversationId == null
        ? null
        : await _chats.conversation(conversationId, bookId: bookId);
    if (conversationId != null && existingConversation == null) {
      throw const ChatException('会话不存在，或不属于当前账本。');
    }

    late ChatConversation conversation;
    late List<ChatMessage> history;
    late ChatMessage userMessage;
    late TurnIntent intent;
    AiAgentRun? run;
    _ResumeTurn? resumeTurn;
    final newConversation = existingConversation ??
        await _chats.createConversation(
          bookId: bookId,
          title: _titleFrom(question),
        );

    if (resumeRunId == null) {
      if (runStore != null) {
        final active = await runStore!.activeRunForConversation(
          conversationId: newConversation.id,
          bookId: bookId,
        );
        if (active != null) {
          throw ChatException(
            '当前会话还有未完成的运行，请先恢复或停止。',
            conversationId: newConversation.id,
          );
        }
      }
      conversation = newConversation;
      history = await _chats.messages(conversation.id);
      intent = const TurnIntentClassifier().classify(
        question: question,
        history: [
          for (final message in history)
            TurnIntentHistoryEntry(
              role: switch (message.role) {
                ChatMessageRole.user => TurnIntentRole.user,
                ChatMessageRole.assistant => TurnIntentRole.assistant,
                ChatMessageRole.tool => TurnIntentRole.tool,
              },
              content: message.content,
              hasAmbiguousCandidates:
                  message.structured.ambiguousCandidates.isNotEmpty,
              hasActionPlanId: message.structured.actionPlanId != null ||
                  message.structured.actionPlanIds.isNotEmpty,
              toolNames: message.structured.toolNames,
            ),
        ],
      );
      userMessage = await _chats.appendMessage(
        conversationId: conversation.id,
        role: ChatMessageRole.user,
        content: question,
      );
      final toolBudget = settings.hasExplicitReasoningLevel
          ? settings.effectiveMaxToolRounds
          : maxToolRounds;
      final modelBudget =
          maxModelRequests ?? (toolBudget < 0 ? 4 : toolBudget + 4);
      final planBudget = settings.policy.safeMaxPlansPerTurn;
      final taskSummary = <String, Object?>{
        'intent': intent.kind.name,
        'permissions': _permissionSummary(settings),
        'budgets': {
          'max_tool_rounds': toolBudget,
          'max_model_requests': modelBudget,
          'max_autonomous_plans': planBudget,
        },
      };
      try {
        run = await runStore?.start(
          conversationId: conversation.id,
          bookId: bookId,
          userMessageId: userMessage.id,
          reasoningLevel: settings.reasoningLevel,
          executionMode: settings.chatExecutionMode.name,
          memoryMode: settings.memoryMode.name,
          intent: intent.kind,
          remainingRequests: modelBudget,
          remainingAutonomousPlans: planBudget,
          taskSummary: taskSummary,
          exclusive: true,
        );
        if (run != null) _activeRuns.add(run.id);
      } on AiAgentRunBusyException {
        throw ChatException(
          '当前会话还有未完成的运行，请先恢复或停止。',
          conversationId: conversation.id,
        );
      }
    } else {
      resumeTurn = await _prepareResumeTurn(
        bookId: bookId,
        runId: resumeRunId,
        settings: settings,
        confirmedPlanId: confirmedPlanId,
      );
      settings = resumeTurn.settings;
      conversation = resumeTurn.conversation;
      history = resumeTurn.history;
      userMessage = resumeTurn.userMessage;
      intent = TurnIntent(
        kind: resumeTurn.run.intent,
        effectiveText: question,
      );
      run = resumeTurn.run;
    }

    history = _memoryScopedHistory(history, settings.memoryMode);
    final stop = stopSignal ?? RunStopSignal();
    final usage = resumeTurn == null
        ? _UsageTotals.fresh()
        : _UsageTotals.fromSummary(resumeTurn.run.taskSummary);
    final budget = _loopBudget(resumeTurn, settings);
    var nextEventSequence =
        _positiveInt(resumeTurn?.run.taskSummary['event_sequence']) ?? 0;
    void trackRunEvent(RunEvent event) {
      nextEventSequence = event.sequence + 1;
      onEvent?.call(event);
    }

    final loop = AgentLoop(
      reasoningLevel: settings.reasoningLevel,
      maxToolRounds: budget.maxToolRounds,
      maxAutonomousPlans: budget.maxAutonomousPlans,
      maxModelRequests: budget.maxModelRequests,
      initialToolRounds: budget.usedToolRounds,
      initialAutonomousPlans: budget.usedAutonomousPlans,
      initialModelRequests: budget.usedModelRequests,
      initialPermissionRetries: budget.usedPermissionRetries,
      initialFinalRequests: budget.usedFinalRequests,
      initialSequence: nextEventSequence,
      runId: run?.id ?? _newLocalRunId(),
      stopSignal: stop,
      onEvent: trackRunEvent,
    );
    loop.emitEvent(RunEventPhase.started);
    final checkpoint = run == null
        ? null
        : _CheckpointCoordinator(
            store: runStore!,
            runId: run.id,
            userMessageId: userMessage.id,
            usage: usage,
            loop: loop,
          );

    if (resumeTurn != null) {
      if (resumeTurn.pendingPlans.isNotEmpty) {
        return _resumeConfirmationCard(
          resumeTurn: resumeTurn,
          settings: settings,
          loop: loop,
        );
      }
      if (resumeTurn.unknownWrite) {
        await _pauseRun(run, reason: 'execution_unconfirmed');
        throw ChatException(
          '上次写入结果尚未核对，已暂停恢复；请先确认计划状态。',
          conversationId: conversation.id,
        );
      }
      if (resumeTurn.invalidPlanNotes.isNotEmpty) {
        final message = resumeTurn.invalidPlanNotes.join('\n');
        final assistant = await _chats.appendMessage(
          conversationId: conversation.id,
          role: ChatMessageRole.assistant,
          content: message,
          structuredJson: jsonEncode(
            ChatMessageStructured(
              toolNames: const ['resume_action_plan'],
            ).toJson(),
          ),
          model: settings.model,
        );
        await checkpoint?.saveEventSequence(
          nextEventSequence,
          remainingRequests: loop.remainingModelRequests,
        );
        _releaseRun(run);
        await runStore?.complete(run!.id);
        loop.emitEvent(RunEventPhase.answerDelta, publicMessage: message);
        loop.emitEvent(RunEventPhase.completed);
        return ChatTurnResult(
          conversation: await _chats.conversation(
                conversation.id,
                bookId: bookId,
              ) ??
              conversation,
          userMessage: userMessage,
          assistantMessage: assistant,
        );
      }
    }

    if (resumeRunId == null) {
      final resumed = await _resumeExistingPlan(
        conversation: conversation,
        userMessage: userMessage,
        history: history,
        question: question,
        settings: settings,
      );
      if (resumed != null) {
        if (run != null) await runStore?.complete(run.id);
        _releaseRun(run);
        loop.emitEvent(
          RunEventPhase.answerDelta,
          publicMessage: resumed.assistantMessage.content,
        );
        loop.emitEvent(RunEventPhase.completed);
        return resumed;
      }
    }

    final memories = await _loadMemories(
      bookId: bookId,
      conversationId: conversation.id,
      mode: settings.memoryMode,
    );
    final memoryEnabled =
        _tools.memoryStore != null && settings.memoryMode != AiMemoryMode.off;
    final protocolSession = _chatClient is OpenAiCompatibleChatClient
        ? ToolProtocolSession.forSettings(
            settings: settings,
            legacySystemPrompt: buildChatSystemPrompt(
              autonomous: settings.isAutonomous,
              maxToolRounds: loop.maxToolRounds,
              reasoningLevel: settings.reasoningLevel,
              memoryEnabled: memoryEnabled,
            ),
            memoryStoreAvailable: _tools.memoryStore != null,
            canRetryRequest: () =>
                !loop.isStopped && loop.tryBeginModelRequest(),
          )
        : null;

    final observations = <ChatToolObservation>[
      ...?resumeTurn?.observations,
    ];
    final sources = <ChatSource>[];
    final toolNames = <String>[];
    AiTransactionDraft? draft;
    ChatAction? action;
    AiActionPlan? actionPlan;
    final unconfirmedPlanIds = <String>[];
    final ambiguousCandidates = <ChatTransactionRef>[];
    final autoExecuted = <String>[];
    final failedCallSignatures = <String>{};
    final repeatedFailureRejections = <String, int>{};
    String? correction;
    String? writeBlockedReason = resumeTurn?.continuationCancelled == true
        ? '修改计划已取消，当前只能继续只读查询，不能再次准备或执行写入。'
        : null;
    String? preflightFailureReason;
    var autoPlanReceiptPersisted = false;
    var toolsInitialized = false;
    var answerDeltaSent = false;
    final answerGuard = _StreamedAnswerGuard();

    void recordCompletionUsage(AiChatResult result) {
      usage.add(result);
    }

    void onAnswerDelta(String delta) {
      final safe = answerGuard.add(delta);
      if (safe == null || safe.isEmpty) return;
      answerDeltaSent = true;
      loop.emitEvent(RunEventPhase.answerDelta, publicMessage: safe);
    }

    Future<ChatToolExecution> invokeTool(ToolCall call) async {
      Future<ChatToolExecution> execute() => _tools.withMemoryMode(
            settings.memoryMode,
            () => _tools.execute(
              call.name,
              call.arguments,
              conversationId: conversation.id,
              turnId: userMessage.id,
              activateLowRiskMemory: settings.memoryMode != AiMemoryMode.off &&
                  intent.kind == TurnIntentKind.memorySave,
            ),
          );
      final activeCheckpoint = checkpoint;
      final planStore = _tools.planStore;
      if (activeCheckpoint == null || planStore == null) return execute();
      final stepKey = activeCheckpoint.dispatchStepKey(
        call,
        modelRequest: loop.modelRequests,
      );
      final reservation = await activeCheckpoint.reserve(
        stepKey: stepKey,
        call: call,
      );
      if (reservation == null) {
        throw const ChatToolException(
          '任务已停止或运行额度不足，操作未执行。',
          code: 'run_stopped',
        );
      }
      try {
        return await planStore.withTurnScope(
          userMessageId: userMessage.id,
          runId: run!.id,
          stepKey: stepKey,
          action: execute,
        );
      } catch (error) {
        final failure = ToolFailure.classify(error);
        await runStore?.recordObservation(
          runId: run!.id,
          observation: ChatToolObservation(
            tool: call.name,
            arguments: call.arguments,
            result: failure.toResult(),
          ),
          stepKey: stepKey,
          status: AiAgentStepStatus.failed.name,
        );
        rethrow;
      }
    }

    Future<void> recordStep(
      ChatToolObservation observation, {
      String status = 'completed',
      String? planId,
      String? stepKey,
    }) async {
      final activeRun = run;
      if (activeRun == null) return;
      await runStore?.recordObservation(
        runId: activeRun.id,
        observation: observation,
        stepKey: stepKey ??
            checkpoint?.stepKeyFor(
              (
                wireId: '',
                name: observation.tool,
                arguments: observation.arguments,
              ),
              modelRequest: loop.modelRequests,
            ),
        status: status,
        planId: planId,
      );
    }

    Future<ToolResult> applyOutcome(
      ToolCallOutcome outcome, {
      bool recordToolName = true,
    }) async {
      final call = outcome.call;
      if (recordToolName) toolNames.add(call.name);
      correction = null;
      var resultIsError = outcome.failed;
      var modelObservation = outcome.observation;
      final execution = outcome.execution;
      if (execution != null) {
        failedCallSignatures.remove(ToolBatchScheduler.signatureOf(call));
        final observation = execution.observation;
        final newlyPreparedPlan = execution.actionPlan;
        AiActionPreflightResult? preflight;
        var publishablePlan = newlyPreparedPlan;
        if (newlyPreparedPlan != null) {
          preflight = await _preflightPreparedPlan(
            newlyPreparedPlan,
            conversationId: conversation.id,
            settings: settings,
          );
          if (!preflight.allowed) {
            publishablePlan = null;
            preflightFailureReason = preflight.publicReason;
            writeBlockedReason = '修改计划预检未通过，不能换工具或拆成多次写入绕过；请重新查询后生成新计划。';
            ambiguousCandidates.clear();
            actionPlan = null;
            unconfirmedPlanIds.remove(newlyPreparedPlan.id);
            failedCallSignatures.add(ToolBatchScheduler.signatureOf(call));
            await _tools.invalidateActionPlan(
              newlyPreparedPlan,
              message: preflight.publicReason,
              stale: preflight.stale,
            );
          }
        }
        final effectiveObservation = preflight != null && !preflight.allowed
            ? ChatToolObservation(
                tool: 'plan_preflight',
                arguments: {
                  'action_type': newlyPreparedPlan!.type.wireName,
                },
                result: preflight.toModelJson(),
              )
            : observation;
        observations.add(effectiveObservation);
        final stepKey = checkpoint?.stepKeyFor(
          call,
          modelRequest: loop.modelRequests,
        );
        await recordStep(
          effectiveObservation,
          stepKey: stepKey,
          status: publishablePlan != null
              ? AiAgentStepStatus.awaitingConfirmation.name
              : (preflight != null && !preflight.allowed
                  ? AiAgentStepStatus.failed.name
                  : AiAgentStepStatus.completed.name),
          planId: publishablePlan?.id ?? newlyPreparedPlan?.id,
        );
        if (preflight == null || preflight.allowed) {
          sources.addAll(execution.sources);
        }
        draft = execution.draft ?? draft;
        action = execution.action ?? action;
        if (execution.ambiguousCandidates.isNotEmpty) {
          ambiguousCandidates
            ..clear()
            ..addAll(execution.ambiguousCandidates);
          actionPlan = null;
        } else if (publishablePlan != null) {
          ambiguousCandidates.clear();
          actionPlan = publishablePlan;
          if (publishablePlan.status == AiActionPlanStatus.applied) {
            unconfirmedPlanIds.remove(publishablePlan.id);
            observations.add(_appliedPlanObservation(publishablePlan));
          } else if (!unconfirmedPlanIds.contains(publishablePlan.id)) {
            unconfirmedPlanIds.add(publishablePlan.id);
          }
        }
        await _chats.appendMessage(
          conversationId: conversation.id,
          role: ChatMessageRole.tool,
          content: jsonEncode(effectiveObservation.result),
          structuredJson: jsonEncode({
            'tool': effectiveObservation.tool,
            'arguments': effectiveObservation.arguments,
            'result': effectiveObservation.result,
          }),
        );
        modelObservation = publishablePlan?.status == AiActionPlanStatus.applied
            ? _appliedPlanObservation(publishablePlan!)
            : effectiveObservation;
        resultIsError = preflight != null && !preflight.allowed;
        final hasAmbiguous = execution.ambiguousCandidates.isNotEmpty;
        if (publishablePlan != null) {
          loop.emitEvent(
            RunEventPhase.preflight,
            tool: call.name,
            publicMessage: '修改计划预检通过。',
          );
        } else if (preflight != null) {
          loop.emitEvent(
            RunEventPhase.preflight,
            tool: call.name,
            publicMessage: '预检未通过，已移除可确认卡片。',
          );
        }
        if (loop.isStopped) {
          if (publishablePlan != null || hasAmbiguous) {
            loop.emitEvent(
              RunEventPhase.awaitingConfirmation,
              tool: call.name,
              publicMessage: publishablePlan != null
                  ? '任务已停止，修改计划等待确认。'
                  : '任务已停止，候选交易等待选择。',
            );
          }
          throw const _RunStopped();
        }
        if (hasAmbiguous) {
          loop.emitEvent(
            RunEventPhase.awaitingConfirmation,
            tool: call.name,
            publicMessage: '等待选择候选交易。',
          );
        }

        final turnPolicy = ActionPolicy(
          autonomous: settings.isAutonomous,
          policy: policyLimitsFromSettings(settings.policy),
          maxAutonomousTargetCount: settings.policy.safeMaxTargets,
          plansThisTurn: loop.autonomousPlans,
        );
        final policyDecision = publishablePlan == null
            ? null
            : turnPolicy.decide(
                intent,
                _IntentPlanAdapter(publishablePlan),
              );
        final hasTruncated = _hasTruncatedQuery(observations);
        final latestRejection = settings.isAutonomous && publishablePlan != null
            ? _latestAutonomousRejection(
                bookId: bookId,
                original: settings,
                intent: intent,
                plan: publishablePlan,
                plansThisTurn: loop.autonomousPlans,
              )
            : null;
        if (settings.isAutonomous &&
            publishablePlan != null &&
            publishablePlan.status != AiActionPlanStatus.applied &&
            autoExecutePlan != null &&
            policyDecision!.autoExecute &&
            latestRejection == null &&
            !hasTruncated &&
            loop.tryAutonomousPlan() &&
            (await checkpoint?.reserveAutonomousPlan() ?? true)) {
          if (loop.isStopped) throw const _RunStopped();
          final pendingPlan = publishablePlan;
          try {
            final applied = await autoExecutePlan!(pendingPlan);
            if (applied.status != AiActionPlanStatus.applied) {
              throw const AiActionException(
                '没有确认到计划的完成状态，请查看计划卡片。',
              );
            }
            actionPlan = applied;
            unconfirmedPlanIds.remove(pendingPlan.id);
            final summary = applied.summary;
            autoExecuted.add('已自动执行：$summary');
            final autoObservation = ChatToolObservation(
              tool: 'auto_execute_action_plan',
              arguments: {'action_type': applied.type.wireName},
              result: {
                'status': applied.status.name,
                'summary': summary,
                'target_count': applied.targetCount,
              },
            );
            observations.add(autoObservation);
            await recordStep(
              autoObservation,
              stepKey: 'auto-${applied.id}',
              status: AiAgentStepStatus.completed.name,
              planId: applied.id,
            );
            await _persistAutoReceipt(run, applied.id);
            toolNames.add(autoObservation.tool);
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.tool,
              content: jsonEncode(autoObservation.result),
              structuredJson: jsonEncode({
                'tool': autoObservation.tool,
                'arguments': autoObservation.arguments,
                'result': autoObservation.result,
              }),
            );
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.assistant,
              content: '已按自主模式执行：$summary',
              structuredJson: jsonEncode(
                ChatMessageStructured(
                  actionPlanId: applied.id,
                  toolNames: const ['auto_execute_action_plan'],
                  autoExecuted: [summary],
                ).toJson(),
              ),
              model: settings.model,
            );
            autoPlanReceiptPersisted = true;
            modelObservation = autoObservation;
            resultIsError = false;
            loop.emitEvent(
              RunEventPhase.applied,
              tool: 'auto_execute_action_plan',
              publicMessage: summary,
            );
          } catch (error) {
            unconfirmedPlanIds.remove(pendingPlan.id);
            final message = error is AiActionException
                ? error.message
                : '自动执行失败，请查看计划卡片或重新生成。';
            autoExecuted.add(message);
            final autoObservation = ChatToolObservation(
              tool: 'auto_execute_action_plan',
              arguments: {'action_type': pendingPlan.type.wireName},
              result: {'status': 'failed', 'error': message},
            );
            observations.add(autoObservation);
            await recordStep(
              autoObservation,
              stepKey: 'auto-${pendingPlan.id}',
              status: AiAgentStepStatus.failed.name,
              planId: pendingPlan.id,
            );
            toolNames.add(autoObservation.tool);
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.tool,
              content: jsonEncode(autoObservation.result),
              structuredJson: jsonEncode({
                'tool': autoObservation.tool,
                'arguments': autoObservation.arguments,
                'result': autoObservation.result,
              }),
            );
            await _chats.appendMessage(
              conversationId: conversation.id,
              role: ChatMessageRole.assistant,
              content: message,
              structuredJson: jsonEncode(
                ChatMessageStructured(
                  actionPlanId: pendingPlan.id,
                  toolNames: const ['auto_execute_action_plan'],
                  autoExecuted: [message],
                ).toJson(),
              ),
              model: settings.model,
            );
            autoPlanReceiptPersisted = true;
            modelObservation = autoObservation;
            resultIsError = true;
            writeBlockedReason = '上次写入结果未确认或失败，不能换工具绕过；请先核对计划卡片或等待用户明确指示。';
            failedCallSignatures.add(ToolBatchScheduler.signatureOf(call));
          }
        } else if (settings.isAutonomous && publishablePlan != null) {
          final reason = latestRejection ??
              (hasTruncated
                  ? '查询结果已截断，不能自动修改不完整集合；请在计划卡片核对确认。'
                  : policyDecision?.reason ?? '客户端保留计划卡片等待确认。');
          final skipped = ChatToolObservation(
            tool: 'auto_execute_action_plan',
            arguments: {'action_type': publishablePlan.type.wireName},
            result: {
              'status': 'awaiting_confirmation',
              'reason': reason,
              'risk': publishablePlan.risk.name,
            },
          );
          observations.add(skipped);
          toolNames.add(skipped.tool);
          await _chats.appendMessage(
            conversationId: conversation.id,
            role: ChatMessageRole.tool,
            content: jsonEncode(skipped.result),
            structuredJson: jsonEncode({
              'tool': skipped.tool,
              'arguments': skipped.arguments,
              'result': skipped.result,
            }),
          );
          modelObservation = skipped;
          if (latestRejection != null) {
            writeBlockedReason = latestRejection;
          } else if (policyDecision != null && !policyDecision.allowed) {
            writeBlockedReason = policyDecision.reason;
          }
          loop.emitEvent(
            RunEventPhase.awaitingConfirmation,
            tool: call.name,
            publicMessage: reason,
          );
        } else if (publishablePlan != null) {
          loop.emitEvent(
            RunEventPhase.awaitingConfirmation,
            tool: call.name,
            publicMessage: '修改计划等待确认。',
          );
        }
      } else {
        final failureObservation = outcome.observation;
        observations.add(failureObservation);
        await recordStep(
          failureObservation,
          stepKey: checkpoint?.stepKeyFor(
            call,
            modelRequest: loop.modelRequests,
          ),
          status: AiAgentStepStatus.failed.name,
        );
        if (outcome.attempts > 0) {
          failedCallSignatures.add(ToolBatchScheduler.signatureOf(call));
        }
        await _chats.appendMessage(
          conversationId: conversation.id,
          role: ChatMessageRole.tool,
          content: jsonEncode(failureObservation.result),
          structuredJson: jsonEncode({
            'tool': failureObservation.tool,
            'arguments': failureObservation.arguments,
            'result': failureObservation.result,
          }),
        );
      }
      return ToolResult(
        wireId: call.wireId,
        result: modelObservation.toModelJson(),
        isError: resultIsError,
      );
    }

    try {
      while (true) {
        if (loop.isStopped) throw const _RunStopped();
        final forceFinal = loop.forceFinal;
        if (!loop.tryBeginModelRequest()) {
          throw ChatException(
            forceFinal ? '工具额度已用完，只允许一次最终回答。' : '模型请求次数已用完，请重新发起请求。',
          );
        }
        loop.emitEvent(
          RunEventPhase.deciding,
          publicMessage: forceFinal ? '正在整理已有结果。' : null,
        );
        if (checkpoint != null &&
            !await checkpoint.saveEventSequence(
              nextEventSequence,
              remainingRequests: loop.remainingModelRequests,
            )) {
          throw const ChatException('运行进度保存失败，已停止继续请求。');
        }
        final session = protocolSession;
        if (session != null && forceFinal) {
          session.disableToolsForFinalRequest();
        }
        session?.prepareForRequest(settings);
        final windowBytes = ChatContextBuilder.contextWindowBytes(
          settings.reasoningLevel,
        );
        final schemaJson = session?.activeToolSchemaJson(settings);
        final systemPrompt = buildChatSystemPrompt(
          forceFinal: forceFinal,
          autonomous: settings.isAutonomous,
          maxToolRounds: loop.maxToolRounds,
          reasoningLevel: settings.reasoningLevel,
          nativeTools: session != null && session.nativeToolsEnabled,
          memoryEnabled: memoryEnabled,
        );
        final schemaBytes =
            schemaJson == null ? 0 : utf8.encode(schemaJson).length;
        final systemBytes = utf8.encode(systemPrompt).length;
        final legacySystem = session?.legacySystemPrompt;
        final legacySystemBytes =
            legacySystem == null ? 0 : utf8.encode(legacySystem).length;
        final fixedSystemBytes =
            legacySystemBytes > systemBytes ? legacySystemBytes : systemBytes;
        final maxRequestBytes = windowBytes +
            fixedSystemBytes +
            schemaBytes +
            utf8.encode(question).length +
            4096;
        final toolSchema = schemaJson;
        final completion = await _completeUnlessStopped(
          AiChatRequest(
            settings: settings,
            systemPrompt: systemPrompt,
            userPrompt: _contextBuilder.buildUserPrompt(
              question: question,
              pageContext: pageContext,
              history: history,
              observations: observations,
              forceFinal: forceFinal,
              autonomous: settings.isAutonomous,
              correction: correction,
              memories: memories,
              reasoningLevel: settings.reasoningLevel,
              remainingToolRounds: loop.remainingToolRounds,
              memoryMode: settings.memoryMode,
              conversationId: conversation.id,
              bookId: bookId,
              systemPrompt: systemPrompt,
              toolSchema: toolSchema,
            ),
            reasoningLevel: settings.reasoningLevel,
            timeout: settings.hasExplicitReasoningLevel
                ? settings.effectiveReasoningTimeout
                : null,
            protocolSession: session,
            streaming: true,
            maxRequestBytes: maxRequestBytes,
            stopSignal: stop,
            onAnswerDelta: onAnswerDelta,
          ),
          stop,
        );
        if (completion == null || loop.isStopped) {
          throw const _RunStopped();
        }
        if (checkpoint != null &&
            !await checkpoint.saveEventSequence(
              nextEventSequence,
              remainingRequests: loop.remainingModelRequests,
            )) {
          throw const ChatException('模型请求额度保存失败，已停止继续请求。');
        }
        recordCompletionUsage(completion);
        final ModelStep step;
        if (completion.toolCalls.isNotEmpty) {
          step = ToolBatch([
            for (final call in completion.toolCalls)
              (
                wireId: call.wireId,
                name: call.name,
                arguments: call.arguments,
              ),
          ]);
        } else if (session != null &&
            session.lockedProtocol != null &&
            session.nativeToolsEnabled) {
          step = FinalAnswer(completion.text);
        } else {
          step = parseChatModelStep(completion.text);
        }

        if (step is FinalAnswer) {
          final answer = step.text.trim();
          if (answer.isEmpty) {
            throw const ChatException('模型没有返回可展示的回答。');
          }
          if (!forceFinal &&
              _shouldCorrectPermissionRequest(
                answer,
                toolRounds: loop.toolRounds,
                observations: observations,
                hasDraft: draft != null,
                hasPlan: actionPlan != null,
              ) &&
              loop.tryPermissionRetry()) {
            correction = '用户已经明确要求继续。不要请求许可，也不要重复澄清。'
                '读取和生成预览都无需确认；请立即调用最合适的工具。'
                '若用户说“全部”，查询流水用 allTime=true、limit=50；'
                '多笔交易只改分类时直接调用 prepare_transaction_update。';
            loop.emitEvent(
              RunEventPhase.replanning,
              publicMessage: '纠正请求权限。',
            );
            continue;
          }
          correction = null;
          final hasAppliedReceipt = observations.any(
            (observation) =>
                observation.tool == 'auto_execute_action_plan' &&
                observation.result['status'] == 'applied',
          );
          final finalAnswer = _correctUnconfirmedWriteClaim(
            answer,
            hasAppliedReceipt: hasAppliedReceipt,
            hasPlan: actionPlan != null,
            preflightFailureReason: preflightFailureReason,
          );
          if (!answerDeltaSent ||
              answerGuard.blocked ||
              finalAnswer != answer) {
            loop.emitEvent(
              RunEventPhase.answerDelta,
              publicMessage: finalAnswer,
            );
          } else {
            final tail = answerGuard.flush();
            if (tail != null && tail.isNotEmpty) {
              loop.emitEvent(
                RunEventPhase.answerDelta,
                publicMessage: tail,
              );
            }
          }
          final structured = ChatMessageStructured(
            sources: _dedupeSources(sources),
            draft: draft,
            action: action,
            actionPlanId:
                unconfirmedPlanIds.isEmpty ? null : unconfirmedPlanIds.last,
            actionPlanIds: List.of(unconfirmedPlanIds),
            ambiguousCandidates: _dedupeTransactionRefs(ambiguousCandidates),
            toolNames: toolNames.toSet().toList(growable: false),
            autoExecuted: autoPlanReceiptPersisted ? const [] : autoExecuted,
          );
          final usageJson = usage.toUsageJson();
          final assistantMessage = await _chats.appendMessage(
            conversationId: conversation.id,
            role: ChatMessageRole.assistant,
            content: finalAnswer,
            structuredJson: jsonEncode({
              ...structured.toJson(),
              'usage': usageJson,
            }),
            model: settings.model,
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
          );
          if (run != null) {
            await checkpoint?.saveEventSequence(
              nextEventSequence,
              remainingRequests: loop.remainingModelRequests,
            );
            await runStore?.complete(
              run.id,
              toolRounds: loop.toolRounds,
            );
          }
          _releaseRun(run);
          await _recordAudit(
            bookId: bookId,
            conversationId: conversation.id,
            plan: actionPlan,
            result: 'agent_final',
            settings: settings,
          );
          final updatedConversation =
              await _chats.conversation(conversation.id, bookId: bookId) ??
                  ChatConversation(
                    id: conversation.id,
                    bookId: conversation.bookId,
                    title: conversation.title,
                    createdAt: conversation.createdAt,
                    updatedAt: _clock().toUtc(),
                  );
          loop.emitEvent(RunEventPhase.completed);
          return ChatTurnResult(
            conversation: updatedConversation,
            userMessage: userMessage,
            assistantMessage: assistantMessage,
          );
        }

        if (forceFinal) {
          throw const ChatException('模型未按要求结束工具调用，请重试。');
        }
        final batch = step as ToolBatch;
        if (batch.calls.isEmpty) {
          throw const ChatException('模型没有返回可执行的工具调用。');
        }
        final plan = ToolBatchPlan.of(batch.calls);

        Future<void> recordRejectedBatch(
          List<ToolCallOutcome> outcomes,
        ) async {
          final results = <ToolResult>[];
          for (final outcome in outcomes) {
            results.add(await applyOutcome(outcome, recordToolName: false));
          }
          if (protocolSession != null &&
              protocolSession.nativeToolsEnabled &&
              protocolSession.lockedProtocol != null) {
            protocolSession.addToolResults(results);
          }
        }

        if (plan.isRejected) {
          await recordRejectedBatch([
            for (final call in batch.calls)
              ToolBatchScheduler.rejectionOutcome(
                call,
                code: 'mixed_batch',
                message: parallelReadOnlyToolNames.contains(call.name)
                    ? '同一批次混合了只读查询与其它操作，已整批拒绝。请先单独发出只读查询，拿到结果后再另行调用准备或写入工具。'
                    : '同一批次混合了只读查询与其它操作，已整批拒绝。请先完成只读查询，再单独调用此工具。',
                nextStep: '请先读后准备，将只读查询与其它工具拆分为两次独立请求。',
              ),
          ]);
          if (loop.isStopped) throw const _RunStopped();
          loop.emitEvent(RunEventPhase.replanning);
          continue;
        }

        final repeatedCalls = [
          for (final call in batch.calls)
            if (failedCallSignatures.contains(
              ToolBatchScheduler.signatureOf(call),
            ))
              call,
        ];
        if (repeatedCalls.isNotEmpty) {
          var terminate = false;
          for (final signature
              in repeatedCalls.map(ToolBatchScheduler.signatureOf).toSet()) {
            final count = (repeatedFailureRejections[signature] ?? 0) + 1;
            repeatedFailureRejections[signature] = count;
            if (count >= 2) terminate = true;
          }
          if (terminate) {
            throw const ChatException(
              '模型连续提交相同的失败参数，已停止重复调用。',
            );
          }
          await recordRejectedBatch([
            for (final call in batch.calls)
              ToolBatchScheduler.rejectionOutcome(
                call,
                code: 'repeated_failure',
                message: '相同参数已失败过，请调整筛选条件或向用户澄清，不要重复相同调用。',
                nextStep: '请更换查询条件，或结束当前尝试并向用户说明需要补充的信息。',
              ),
          ]);
          if (loop.isStopped) throw const _RunStopped();
          loop.emitEvent(RunEventPhase.replanning);
          continue;
        }

        if (!loop.tryReserveToolCalls(batch.calls.length)) {
          final message =
              '剩余工具额度不足：本批需要 ${batch.calls.length} 格，仅剩 ${loop.remainingToolRounds} 格。请缩小查询或操作范围后重试。';
          await recordRejectedBatch([
            for (final call in batch.calls)
              ToolBatchScheduler.rejectionOutcome(
                call,
                code: 'tool_budget_exceeded',
                message: message,
                nextStep: '请减少一次请求中的工具数量，或分步缩小处理范围。',
              ),
          ]);
          if (loop.isStopped) throw const _RunStopped();
          loop.emitEvent(RunEventPhase.replanning);
          continue;
        }

        if (!toolsInitialized) {
          await _tools.ensureInitialized();
          toolsInitialized = true;
        }
        final toolTimeout = settings.hasExplicitReasoningLevel
            ? settings.effectiveReasoningTimeout
            : const Duration(seconds: 30);
        void onAttemptStarted(
          ToolCall call,
          int attempt,
          ToolFailure? failure,
        ) {
          loop.emitEvent(RunEventPhase.toolStarted, tool: call.name);
        }

        void onAttemptFinished(
          ToolCall call,
          int attempt,
          ToolFailure? failure,
        ) {
          loop.emitEvent(
            RunEventPhase.toolFinished,
            tool: call.name,
            publicMessage: failure?.message,
          );
        }

        final batchResults = <ToolResult>[];
        if (plan.mode == ToolBatchMode.parallelReadOnly) {
          final outcomes = await _batchScheduler.executeParallel(
            calls: batch.calls,
            invoke: invokeTool,
            isStopped: () => loop.isStopped,
            tryReserveRetry: loop.tryConsumeToolRound,
            timeout: toolTimeout,
            onAttemptStarted: onAttemptStarted,
            onAttemptFinished: onAttemptFinished,
          );
          if (loop.isStopped) throw const _RunStopped();
          for (final outcome in outcomes) {
            batchResults.add(await applyOutcome(outcome));
          }
        } else {
          for (final call in batch.calls) {
            if (loop.isStopped) throw const _RunStopped();
            ToolCallOutcome outcome;
            final blocked = writeBlockedReason;
            if (blocked != null &&
                (!ToolBatchScheduler.isReadOnlyTool(call.name) ||
                    call.name.startsWith('memory_'))) {
              outcome = ToolBatchScheduler.rejectionOutcome(
                call,
                code: 'write_blocked',
                message: blocked,
                nextStep: '请让用户先核对计划卡片或明确指示，不能换工具绕过。',
              );
            } else {
              outcome = await _batchScheduler.executeOne(
                call: call,
                invoke: invokeTool,
                isStopped: () => loop.isStopped,
                tryReserveRetry: loop.tryConsumeToolRound,
                timeout: null,
                onAttemptStarted: onAttemptStarted,
                onAttemptFinished: onAttemptFinished,
              );
            }
            batchResults.add(await applyOutcome(outcome));
          }
        }
        final sessionForResults = protocolSession;
        if (sessionForResults != null &&
            sessionForResults.nativeToolsEnabled &&
            sessionForResults.lockedProtocol != null) {
          sessionForResults.addToolResults(batchResults);
        }
        if (loop.isStopped) throw const _RunStopped();
        if (run != null && unconfirmedPlanIds.isNotEmpty) {
          throw const _AwaitingConfirmation();
        }
        loop.emitEvent(RunEventPhase.replanning);
      }
    } on _AwaitingConfirmation {
      final message = unconfirmedPlanIds.length == 1
          ? '修改计划已生成，请在上方卡片核对并确认；确认后我会继续剩余查询。'
          : '已生成 ${unconfirmedPlanIds.length} 个修改计划，请逐项核对并确认；确认后我会继续剩余查询。';
      final assistant = await _chats.appendMessage(
        conversationId: conversation.id,
        role: ChatMessageRole.assistant,
        content: message,
        structuredJson: jsonEncode(
          ChatMessageStructured(
            actionPlanId: unconfirmedPlanIds.last,
            actionPlanIds: List.of(unconfirmedPlanIds),
            toolNames: const ['resume_action_plan'],
          ).toJson(),
        ),
        model: settings.model,
      );
      await _markAwaitingConfirmation(run);
      loop.emitEvent(RunEventPhase.answerDelta, publicMessage: message);
      loop.emitEvent(
        RunEventPhase.awaitingConfirmation,
        publicMessage: '修改计划等待确认。',
      );
      await checkpoint?.saveEventSequence(
        nextEventSequence,
        remainingRequests: loop.remainingModelRequests,
      );
      _releaseRun(run);
      return ChatTurnResult(
        conversation:
            await _chats.conversation(conversation.id, bookId: bookId) ??
                conversation,
        userMessage: userMessage,
        assistantMessage: assistant,
      );
    } on _RunStopped {
      loop.emitEvent(
        RunEventPhase.stopping,
        publicMessage: '正在停止当前任务。',
      );
      loop.emitEvent(
        RunEventPhase.paused,
        publicMessage: '任务已暂停，可稍后继续。',
      );
      await checkpoint?.saveEventSequence(
        nextEventSequence,
        remainingRequests: loop.remainingModelRequests,
      );
      await _pauseRun(run, reason: 'user_stop');
      _releaseRun(run);
      throw ChatRunStoppedException(conversationId: conversation.id);
    } on ChatException catch (error) {
      loop.emitEvent(RunEventPhase.failed, publicMessage: error.message);
      _releaseRun(run);
      await _failRun(run, 'chat_exception');
      throw ChatException(error.message, conversationId: conversation.id);
    } on AiChatException catch (error) {
      if (_isRecoverableModelError(error)) {
        await checkpoint?.saveEventSequence(
          nextEventSequence,
          remainingRequests: loop.remainingModelRequests,
        );
        await _pauseRun(run, reason: 'model_recoverable');
        _releaseRun(run);
        throw ChatException(error.message, conversationId: conversation.id);
      }
      loop.emitEvent(RunEventPhase.failed, publicMessage: error.message);
      _releaseRun(run);
      await _failRun(run, 'model_exception');
      throw ChatException(error.message, conversationId: conversation.id);
    } on ChatProtocolException catch (error) {
      final message = '模型返回格式不正确：${error.message}';
      loop.emitEvent(RunEventPhase.failed, publicMessage: message);
      _releaseRun(run);
      await _failRun(run, 'protocol_exception');
      throw ChatException(message, conversationId: conversation.id);
    } catch (error) {
      loop.emitEvent(
        RunEventPhase.failed,
        publicMessage: '对话请求失败，请稍后重试。',
      );
      _releaseRun(run);
      await _failRun(run, 'agent_exception');
      throw ChatException(
        '对话请求失败：$error',
        conversationId: conversation.id,
      );
    }
  }

  Future<_ResumeTurn> _prepareResumeTurn({
    required String bookId,
    required String runId,
    required AiSettings settings,
    String? confirmedPlanId,
  }) async {
    final store = runStore;
    final plans = _tools.planStore;
    if (store == null) throw const ChatException('运行记录尚未配置。');
    final loaded = await store.loadRun(runId);
    if (loaded == null || loaded.bookId != bookId || !loaded.isResumable) {
      throw const ChatException('任务不存在、已完成或不可恢复。');
    }
    var run = loaded;
    var claimed = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final latest = await store.loadRun(runId);
      if (latest == null) break;
      final updated = await store.updateCheckpoint(
        runId: runId,
        expectedRevision: latest.revision,
        status: AiAgentRunStatus.running,
        clearPauseReason: true,
      );
      if (updated) {
        run = (await store.loadRun(runId))!;
        claimed = true;
        break;
      }
    }
    if (!claimed) throw const ChatException('任务已被其他请求恢复或状态已变化。');
    final conversation = await _chats.conversation(
      run.conversationId,
      bookId: bookId,
    );
    if (conversation == null) throw const ChatException('原会话已不存在。');
    final messages = await _chats.messages(conversation.id);
    final userIndex = messages.indexWhere(
      (message) => message.id == run.userMessageId,
    );
    if (userIndex < 0) throw const ChatException('原用户消息已不存在。');
    final userMessage = messages[userIndex];
    final history = messages.take(userIndex).toList(growable: false);
    final effectiveSettings = _restrictResumeSettings(
      settings,
      run.taskSummary,
      run.reasoningLevel,
    );
    final permissions = run.taskSummary['permissions'];
    final originalMemory = permissions is Map
        ? AiMemoryMode.values.firstWhere(
            (mode) => mode.name == permissions['memory_mode'],
            orElse: () => AiMemoryMode.off,
          )
        : AiMemoryMode.off;
    final memoryNarrowed =
        effectiveSettings.memoryMode.index < originalMemory.index;
    final receipts = <String>{
      for (final value
          in (run.taskSummary['receipts'] as List<Object?>? ?? const []))
        value.toString(),
    };
    final steps = await store.stepsForRun(run.id);
    for (final step in steps) {
      final stepKey = step.stepKey;
      if (stepKey != null &&
          stepKey.startsWith('auto-') &&
          step.status == AiAgentStepStatus.completed &&
          step.planId != null) {
        receipts.add(step.planId!);
      }
    }
    var receiptsChanged = false;
    final observations = <ChatToolObservation>[];
    final pendingPlans = <AiActionPlan>[];
    final invalidPlanNotes = <String>[];
    var unknownWrite = false;
    var continuationCancelled = false;
    final cancelledPlanIds = <String>{};

    void addCancelledFact(AiActionPlan plan) {
      if (!cancelledPlanIds.add(plan.id)) return;
      continuationCancelled = true;
      observations.add(
        ChatToolObservation(
          tool: 'auto_execute_action_plan',
          arguments: {'action_type': plan.type.wireName},
          result: {
            'status': AiActionPlanStatus.cancelled.name,
            'message': plan.errorMessage ?? '修改计划已取消。',
          },
        ),
      );
    }

    Future<void> appendReceipt(AiActionPlan plan) async {
      final observation = _appliedPlanObservation(plan);
      observations.add(observation);
      await store.recordObservation(
        runId: run.id,
        observation: observation,
        stepKey: 'auto-${plan.id}',
        status: AiAgentStepStatus.completed.name,
        planId: plan.id,
      );
      await _chats.appendMessage(
        conversationId: conversation.id,
        role: ChatMessageRole.tool,
        content: jsonEncode(observation.result),
        structuredJson: jsonEncode({
          'tool': observation.tool,
          'arguments': observation.arguments,
          'result': observation.result,
          'plan_ref': plan.id,
        }),
      );
    }

    for (final step in steps) {
      final stepKey = step.stepKey;
      if (stepKey == null || stepKey.startsWith('auto-')) continue;
      if ((memoryNarrowed ||
              effectiveSettings.memoryMode == AiMemoryMode.off) &&
          step.toolName.startsWith('memory_')) {
        continue;
      }
      var planId = step.planId;
      AiActionPlan? plan;
      if (planId != null && plans != null) {
        plan = await plans.getBoundPlanForStep(
          runId: run.id,
          stepKey: stepKey,
          bookId: bookId,
        );
      }
      if (planId != null && plan == null) {
        unknownWrite = true;
        continue;
      }
      if (plan == null) {
        observations.add(
          ChatToolObservation(
            tool: step.toolName,
            arguments: step.arguments,
            result: step.result,
          ),
        );
        continue;
      }
      if (plans == null) {
        unknownWrite = true;
        continue;
      }
      if (plan.status == AiActionPlanStatus.executing) {
        await plans.recoverInterruptedExecutions(bookId: bookId);
        plan = await plans.getBoundPlanForStep(
          runId: run.id,
          stepKey: stepKey,
          bookId: bookId,
        );
      }
      if (plan == null || plan.status == AiActionPlanStatus.executing) {
        unknownWrite = true;
        continue;
      }
      switch (plan.status) {
        case AiActionPlanStatus.applied:
          if (receipts.add(plan.id)) {
            receiptsChanged = true;
            await appendReceipt(plan);
          } else {
            observations.add(_appliedPlanObservation(plan));
          }
          await store.updateStepStatus(
            runId: run.id,
            stepKey: stepKey,
            status: AiAgentStepStatus.completed,
            planId: plan.id,
          );
          break;
        case AiActionPlanStatus.awaitingConfirmation:
        case AiActionPlanStatus.prepared:
          pendingPlans.add(plan);
          break;
        case AiActionPlanStatus.expired:
          invalidPlanNotes.add('修改计划已过期，请重新发起修改。');
          break;
        case AiActionPlanStatus.stale:
          invalidPlanNotes.add('账本数据在预览后发生变化，请重新发起修改。');
          break;
        case AiActionPlanStatus.failed:
          invalidPlanNotes.add(
            plan.errorMessage ?? '上次执行失败，请重新发起修改。',
          );
          break;
        case AiActionPlanStatus.cancelled:
          addCancelledFact(plan);
          break;
        case AiActionPlanStatus.executing:
          unknownWrite = true;
          break;
      }
    }

    if (confirmedPlanId != null && plans != null) {
      final confirmed = await plans.get(confirmedPlanId, bookId: bookId);
      if (confirmed == null || confirmed.conversationId != conversation.id) {
        throw const ChatException('修改计划不属于原会话，不能继续后续查询。');
      }
      pendingPlans.removeWhere((plan) => plan.id == confirmed.id);
      if (confirmed.status == AiActionPlanStatus.applied) {
        if (receipts.add(confirmed.id)) {
          receiptsChanged = true;
          await appendReceipt(confirmed);
        }
      } else if (confirmed.status == AiActionPlanStatus.cancelled) {
        addCancelledFact(confirmed);
      } else {
        throw const ChatException('修改计划已过期、失效或未完成执行，不能复用。');
      }
    }

    if (receiptsChanged) {
      run = await store.loadRun(run.id) ?? run;
      final updated = await store.updateCheckpoint(
        runId: run.id,
        expectedRevision: run.revision,
        taskSummary: {...run.taskSummary, 'receipts': receipts.toList()},
      );
      if (!updated) throw const ChatException('任务状态已变化，请刷新后重试。');
      run = await store.loadRun(run.id) ?? run;
    }

    return _ResumeTurn(
      run: run,
      settings: effectiveSettings,
      conversation: conversation,
      userMessage: userMessage,
      history: history,
      observations: observations,
      pendingPlans: pendingPlans,
      invalidPlanNotes: invalidPlanNotes,
      unknownWrite: unknownWrite,
      continuationCancelled: continuationCancelled,
    );
  }

  Future<ChatTurnResult> _resumeConfirmationCard({
    required _ResumeTurn resumeTurn,
    required AiSettings settings,
    required AgentLoop loop,
  }) async {
    final run = resumeTurn.run;
    final latest = await runStore?.loadRun(run.id);
    if (latest != null &&
        latest.status != AiAgentRunStatus.awaitingConfirmation &&
        latest.status != AiAgentRunStatus.completed &&
        latest.status != AiAgentRunStatus.failed) {
      await runStore?.updateCheckpoint(
        runId: latest.id,
        expectedRevision: latest.revision,
        status: AiAgentRunStatus.awaitingConfirmation,
        pauseReason: 'awaiting_confirmation',
      );
    }
    final messages = await _chats.messages(resumeTurn.conversation.id);
    final plannedIds = {
      for (final plan in resumeTurn.pendingPlans) plan.id,
    };
    ChatMessage? existing;
    for (final message in messages.reversed) {
      if (message.id == resumeTurn.userMessage.id) break;
      if (message.role != ChatMessageRole.assistant) continue;
      final structured = message.structured;
      final ids = structured.actionPlanIds.isEmpty
          ? <String>[
              if (structured.actionPlanId != null) structured.actionPlanId!,
            ]
          : structured.actionPlanIds;
      if (ids.any(plannedIds.contains)) {
        existing = message;
        break;
      }
    }
    final assistant = existing ??
        await _chats.appendMessage(
          conversationId: resumeTurn.conversation.id,
          role: ChatMessageRole.assistant,
          content: '已恢复待确认的修改计划。请在上方卡片核对并确认，确认后我会继续未完成的查询。',
          structuredJson: jsonEncode(
            ChatMessageStructured(
              actionPlanId: resumeTurn.pendingPlans.last.id,
              actionPlanIds: [
                for (final plan in resumeTurn.pendingPlans) plan.id,
              ],
              toolNames: const ['resume_action_plan'],
            ).toJson(),
          ),
          model: settings.model,
        );
    final conversation = await _chats.conversation(
          resumeTurn.conversation.id,
          bookId: run.bookId,
        ) ??
        resumeTurn.conversation;
    loop.emitEvent(
      RunEventPhase.answerDelta,
      publicMessage: assistant.content,
    );
    loop.emitEvent(
      RunEventPhase.awaitingConfirmation,
      publicMessage: '修改计划等待确认。',
    );
    return ChatTurnResult(
      conversation: conversation,
      userMessage: resumeTurn.userMessage,
      assistantMessage: assistant,
    );
  }

  ChatToolObservation _appliedPlanObservation(AiActionPlan plan) {
    return ChatToolObservation(
      tool: 'auto_execute_action_plan',
      arguments: {'action_type': plan.type.wireName},
      result: {
        'status': AiActionPlanStatus.applied.name,
        'summary': plan.summary,
        'target_count': plan.targetCount,
      },
    );
  }

  String? _latestAutonomousRejection({
    required String bookId,
    required AiSettings original,
    required TurnIntent intent,
    required AiActionPlan plan,
    required int plansThisTurn,
  }) {
    final latest = latestSettings?.call();
    if (latest == null) return null;
    if (isAppLocked?.call() ?? false) {
      return '应用已锁定，未自动执行；请解锁后在计划卡片确认。';
    }
    final current = currentBookId?.call();
    if (current != null && current != bookId) {
      return '账本已切换，未自动执行；请在当前账本重新发起请求。';
    }
    if (!latest.isAutonomous) {
      return '自主模式已关闭，未自动执行；请在计划卡片确认。';
    }
    final limits = policyLimitsFromSettings(original.policy)
        .intersect(policyLimitsFromSettings(latest.policy));
    final decision = ActionPolicy(
      autonomous: true,
      policy: limits,
      maxAutonomousTargetCount: limits.maxTargets,
      plansThisTurn: plansThisTurn,
    ).decide(intent, _IntentPlanAdapter(plan));
    return decision.autoExecute ? null : decision.reason;
  }

  Future<void> _persistAutoReceipt(AiAgentRun? run, String planId) async {
    final store = runStore;
    if (run == null || store == null) return;
    final steps = await store.stepsForRun(run.id);
    final applied = steps.any(
      (step) =>
          step.stepKey == 'auto-$planId' &&
          step.planId == planId &&
          step.status == AiAgentStepStatus.completed,
    );
    if (!applied) return;
    final latest = await store.loadRun(run.id);
    if (latest == null) return;
    final receipts = {
      for (final value
          in (latest.taskSummary['receipts'] as List<Object?>? ?? const []))
        value.toString(),
    };
    if (!receipts.add(planId)) return;
    await store.updateCheckpoint(
      runId: latest.id,
      expectedRevision: latest.revision,
      taskSummary: {...latest.taskSummary, 'receipts': receipts.toList()},
    );
  }

  _LoopBudget _loopBudget(_ResumeTurn? resumeTurn, AiSettings settings) {
    if (resumeTurn == null) {
      final maxToolRounds = settings.hasExplicitReasoningLevel
          ? settings.effectiveMaxToolRounds
          : this.maxToolRounds;
      final maxRequests =
          maxModelRequests ?? (maxToolRounds < 0 ? 4 : maxToolRounds + 4);
      return _LoopBudget(
        maxToolRounds: maxToolRounds,
        maxModelRequests: maxRequests,
        maxAutonomousPlans: settings.policy.safeMaxPlansPerTurn,
        usedToolRounds: 0,
        usedModelRequests: 0,
        usedAutonomousPlans: 0,
        usedPermissionRetries: 0,
        usedFinalRequests: 0,
      );
    }
    final budgets = resumeTurn.run.taskSummary['budgets'];
    final budgetMap =
        budgets is Map ? Map<String, Object?>.from(budgets) : const {};
    final maxToolRounds = _positiveInt(budgetMap['max_tool_rounds']) ??
        resumeTurn.run.reasoningLevel.maxToolRounds;
    final maxRequests = _positiveInt(budgetMap['max_model_requests']) ??
        (maxToolRounds < 0 ? 4 : maxToolRounds + 4);
    final maxPlans = _positiveInt(budgetMap['max_autonomous_plans']) ??
        settings.policy.safeMaxPlansPerTurn;
    final counters = resumeTurn.run.taskSummary['loop'];
    final counterMap =
        counters is Map ? Map<String, Object?>.from(counters) : const {};
    return _LoopBudget(
      maxToolRounds: maxToolRounds,
      maxModelRequests: maxRequests,
      maxAutonomousPlans: maxPlans,
      usedToolRounds: resumeTurn.run.toolRounds
          .clamp(0, math.max(0, maxToolRounds))
          .toInt(),
      usedModelRequests: (maxRequests - resumeTurn.run.remainingRequests)
          .clamp(0, math.max(0, maxRequests))
          .toInt(),
      usedAutonomousPlans: (maxPlans - resumeTurn.run.remainingAutonomousPlans)
          .clamp(0, math.max(0, maxPlans))
          .toInt(),
      usedPermissionRetries:
          _positiveInt(counterMap['permission_retries']) ?? 0,
      usedFinalRequests: _positiveInt(counterMap['final_requests']) ?? 0,
    );
  }

  Future<void> _markAwaitingConfirmation(AiAgentRun? run) async {
    final store = runStore;
    if (run == null || store == null) return;
    for (var attempt = 0; attempt < 3; attempt++) {
      final latest = await store.loadRun(run.id);
      if (latest == null ||
          latest.status == AiAgentRunStatus.completed ||
          latest.status == AiAgentRunStatus.failed) {
        return;
      }
      final updated = await store.updateCheckpoint(
        runId: latest.id,
        expectedRevision: latest.revision,
        status: AiAgentRunStatus.awaitingConfirmation,
        pauseReason: 'awaiting_confirmation',
      );
      if (updated) return;
    }
  }

  Future<void> _pauseRun(AiAgentRun? run, {required String reason}) async {
    final store = runStore;
    if (run == null || store == null) return;
    for (var attempt = 0; attempt < 3; attempt++) {
      final latest = await store.loadRun(run.id);
      if (latest == null ||
          latest.status == AiAgentRunStatus.completed ||
          latest.status == AiAgentRunStatus.failed) {
        return;
      }
      final paused = await store.updateCheckpoint(
        runId: latest.id,
        expectedRevision: latest.revision,
        status: reason == 'user_stop'
            ? AiAgentRunStatus.stopped
            : AiAgentRunStatus.paused,
        pauseReason: reason,
      );
      if (paused) return;
    }
  }

  Map<String, Object?> _permissionSummary(AiSettings settings) {
    return {
      'autonomous': settings.isAutonomous,
      'execution_mode': settings.chatExecutionMode.name,
      'memory_mode': settings.memoryMode.name,
      'policy': settings.policy.toJson(),
    };
  }

  AiSettings _restrictResumeSettings(
    AiSettings latest,
    Map<String, Object?> summary,
    AiReasoningLevel originalReasoning,
  ) {
    final raw = summary['permissions'];
    if (raw is! Map) {
      return latest.copyWith(
        chatExecutionMode: AiChatExecutionMode.confirm,
        reasoningLevel: originalReasoning,
        memoryMode: AiMemoryMode.off,
      );
    }
    final permissions = Map<String, Object?>.from(raw);
    final originalAutonomous = permissions['autonomous'] == true;
    final originalMemory = AiMemoryMode.values.firstWhere(
      (mode) => mode.name == permissions['memory_mode'],
      orElse: () => AiMemoryMode.off,
    );
    final memoryMode = AiMemoryMode.values[math.min(
      originalMemory.index,
      latest.memoryMode.index,
    )];
    final rawPolicy = permissions['policy'];
    final policy = rawPolicy is Map
        ? _intersectPolicy(
            latest.policy,
            AiAutonomousPolicy.fromJson(
              Map<String, dynamic>.from(rawPolicy),
            ),
          )
        : latest.policy;
    return latest.copyWith(
      chatExecutionMode: originalAutonomous && latest.isAutonomous
          ? AiChatExecutionMode.autonomous
          : AiChatExecutionMode.confirm,
      memoryMode: memoryMode,
      policy: policy,
      reasoningLevel: originalReasoning,
    );
  }

  AiAutonomousPolicy _intersectPolicy(
    AiAutonomousPolicy latest,
    AiAutonomousPolicy original,
  ) {
    BigInt least(String a, String b) {
      final left = BigInt.tryParse(a) ?? BigInt.zero;
      final right = BigInt.tryParse(b) ?? BigInt.zero;
      if (left <= BigInt.zero) return right;
      if (right <= BigInt.zero) return left;
      return left < right ? left : right;
    }

    return AiAutonomousPolicy(
      maxTargets: math.min(latest.safeMaxTargets, original.safeMaxTargets),
      maxAmountMinor:
          least(latest.maxAmountMinor, original.maxAmountMinor).toString(),
      maxPlansPerTurn:
          math.min(latest.safeMaxPlansPerTurn, original.safeMaxPlansPerTurn),
      requireBiometricAboveMinor: least(
        latest.requireBiometricAboveMinor,
        original.requireBiometricAboveMinor,
      ).toString(),
      allowCreateTransaction:
          latest.allowCreateTransaction && original.allowCreateTransaction,
      allowUpdateTransaction:
          latest.allowUpdateTransaction && original.allowUpdateTransaction,
      allowUpdateBudget: latest.allowUpdateBudget && original.allowUpdateBudget,
      allowUpdateCategory:
          latest.allowUpdateCategory && original.allowUpdateCategory,
      allowUpdateAccount:
          latest.allowUpdateAccount && original.allowUpdateAccount,
    );
  }

  int? _positiveInt(Object? value) {
    final parsed = int.tryParse(value?.toString() ?? '');
    return parsed == null || parsed < 0 ? null : parsed;
  }

  String _newLocalRunId() =>
      'local-${_clock().toUtc().microsecondsSinceEpoch}-${_localRunSequence++}';

  Future<AiChatResult?> _completeUnlessStopped(
    AiChatRequest request,
    RunStopSignal signal,
  ) async {
    if (signal.isStopped) return null;
    final completer = Completer<AiChatResult?>();
    void onStopped() {
      if (!completer.isCompleted) completer.complete(null);
    }

    signal.addListener(onStopped);
    Future<AiChatResult> future;
    try {
      future = _chatClient.complete(request);
    } catch (error, stackTrace) {
      signal.removeListener(onStopped);
      Error.throwWithStackTrace(error, stackTrace);
    }
    future.then(
      (result) {
        if (!completer.isCompleted) completer.complete(result);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    try {
      return await completer.future;
    } finally {
      signal.removeListener(onStopped);
    }
  }

  void _releaseRun(AiAgentRun? run) {
    if (run != null) _activeRuns.remove(run.id);
  }

  bool _isRecoverableModelError(AiChatException error) {
    final code = error.code ?? '';
    return code == 'connectionError' ||
        code == 'timeout' ||
        code == 'stream_timeout' ||
        code == 'connection_timeout' ||
        code == 'receive_timeout' ||
        code == 'send_timeout';
  }

  Future<void> _failRun(AiAgentRun? run, String failureCode) async {
    if (run == null) return;
    try {
      await runStore?.fail(run.id, failureCode: failureCode);
    } catch (_) {}
  }

  List<ChatMessage> _memoryScopedHistory(
    List<ChatMessage> history,
    AiMemoryMode mode,
  ) {
    if (mode == AiMemoryMode.allBooks) return history;
    return [
      for (final message in history)
        if (!(message.role == ChatMessageRole.tool &&
            (message.structuredJson?.contains('"tool":"memory_') ?? false)))
          message,
    ];
  }

  Future<List<AiMemory>> _loadMemories({
    required String bookId,
    required String conversationId,
    required AiMemoryMode mode,
  }) async {
    final store = memoryStore;
    if (store == null || mode == AiMemoryMode.off) return const [];
    try {
      return await store.search(
        bookId: bookId,
        conversationId: conversationId,
        mode: mode,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<void> _recordAudit({
    required String bookId,
    required String conversationId,
    required AiActionPlan? plan,
    required String result,
    required AiSettings settings,
  }) async {
    final store = auditStore;
    if (store == null || plan == null) return;
    try {
      await store.record(
        bookId: bookId,
        conversationId: conversationId,
        planId: plan.id,
        actor: 'agent',
        executionMode: settings.chatExecutionMode.name,
        risk: plan.risk.name,
        entity: [
          for (final operation in plan.operations)
            {
              'entity': 'transaction',
              'transaction_id': operation.transactionId,
            },
          for (final operation in plan.dataOperations)
            {
              'entity': operation.entity.name,
              'target_id': operation.targetId,
              'mutation': operation.mutation.name,
            },
        ],
        result: result,
        autonomous: settings.isAutonomous,
      );
    } catch (_) {}
  }

  bool _hasTruncatedQuery(List<ChatToolObservation> observations) {
    for (final observation in observations) {
      final result = observation.result;
      if (result['truncated'] == true) return true;
      final listed = result['listed_count'];
      if (observation.tool == 'list_transactions' &&
          listed is num &&
          listed >= 50) {
        return true;
      }
    }
    return false;
  }

  List<ChatSource> _dedupeSources(List<ChatSource> sources) {
    final seen = <String>{};
    return [
      for (final source in sources)
        if (seen.add(
          '${source.tool}|${source.title}|${source.conditions.entries.map((e) => '${e.key}=${e.value}').join('&')}',
        ))
          source,
    ];
  }

  Future<ChatTurnResult?> _resumeExistingPlan({
    required ChatConversation conversation,
    required ChatMessage userMessage,
    required List<ChatMessage> history,
    required String question,
    required AiSettings settings,
  }) async {
    if (!_isAffirmativeReply(question)) return null;
    final store = _tools.planStore;
    if (store == null) return null;
    var previousUserIndex = -1;
    for (var index = history.length - 1; index >= 0; index--) {
      if (history[index].role == ChatMessageRole.user) {
        previousUserIndex = index;
        break;
      }
    }
    if (previousUserIndex < 0) return null;
    ChatMessage? lastAssistant;
    for (var index = history.length - 1; index > previousUserIndex; index--) {
      final message = history[index];
      if (message.role == ChatMessageRole.assistant &&
          (message.structured.actionPlanId != null ||
              message.structured.actionPlanIds.isNotEmpty)) {
        lastAssistant = message;
        break;
      }
    }
    final structured = lastAssistant?.structured;
    final planId = structured?.actionPlanIds.isNotEmpty == true
        ? structured!.actionPlanIds.last
        : structured?.actionPlanId;
    if (planId == null) return null;
    final plan = await store.get(planId, bookId: conversation.bookId);
    if (plan == null) return null;
    final content = switch (plan.status) {
      AiActionPlanStatus.awaitingConfirmation => settings.isAutonomous
          ? '自主执行已暂停，这个计划还没有写入。请在上方计划卡片确认，或重新开启自主模式后再说一次。'
          : '修改计划已经生成。请在上方计划卡片确认执行，不需要再次发送确认。',
      AiActionPlanStatus.applied => '这个修改计划已经执行完成。',
      AiActionPlanStatus.expired => '这个修改计划已经过期，请重新发起修改。',
      AiActionPlanStatus.stale => '账本数据在预览后发生变化，请重新发起修改。',
      AiActionPlanStatus.failed => '上次执行失败，请重新发起修改。',
      AiActionPlanStatus.cancelled => '这个修改计划已经取消。',
      AiActionPlanStatus.executing => '这个修改计划正在执行，请稍候。',
      AiActionPlanStatus.prepared => '这个修改计划还没有准备好，请重新发起修改。',
    };
    final assistant = await _chats.appendMessage(
      conversationId: conversation.id,
      role: ChatMessageRole.assistant,
      content: content,
      structuredJson: jsonEncode(
        ChatMessageStructured(
          actionPlanId: plan.id,
          toolNames: const ['resume_action_plan'],
        ).toJson(),
      ),
      model: settings.model,
    );
    final updatedConversation = await _chats.conversation(conversation.id,
            bookId: conversation.bookId) ??
        ChatConversation(
          id: conversation.id,
          bookId: conversation.bookId,
          title: conversation.title,
          createdAt: conversation.createdAt,
          updatedAt: _clock().toUtc(),
        );
    return ChatTurnResult(
      conversation: updatedConversation,
      userMessage: userMessage,
      assistantMessage: assistant,
    );
  }

  bool _isAffirmativeReply(String value) {
    final normalized =
        value.trim().toLowerCase().replaceAll(RegExp(r'[\s，。！!、,.]+'), '');
    return const {
      '可以',
      '可以执行',
      '好',
      '好的',
      '行',
      '没问题',
      '确认',
      '确认执行',
      '继续',
      '继续吧',
      '是的',
      '对',
      '嗯',
      '执行',
      'ok',
      'okay',
      'yes',
    }.contains(normalized);
  }

  List<ChatTransactionRef> _dedupeTransactionRefs(
    List<ChatTransactionRef> refs,
  ) {
    final seen = <String>{};
    final selected = <ChatTransactionRef>[];
    for (final ref in refs.reversed) {
      final key = ref.reference ?? ref.id;
      if (seen.add(key)) selected.add(ref);
    }
    return selected.reversed.toList(growable: false);
  }

  Future<AiActionPreflightResult> _preflightPreparedPlan(
    AiActionPlan plan, {
    required String conversationId,
    required AiSettings settings,
  }) async {
    final fastRejection = fastReasoningPlanRejection(
      _IntentPlanAdapter(plan),
      allowsComplexBatch: settings.reasoningLevel.allowsComplexBatch,
    );
    if (fastRejection != null) {
      return AiActionPreflightResult.failed(
        code: 'fast_mode_complex_plan',
        publicReason: fastRejection,
        stale: false,
        requiresRequery: false,
      );
    }
    if (!settings.reasoningLevel.runsPlanPreflight) {
      return AiActionPreflightResult.passed(revision: plan.revision);
    }
    return _tools.preflightActionPlan(
      plan,
      conversationId: conversationId,
    );
  }

  String _correctUnconfirmedWriteClaim(
    String answer, {
    required bool hasAppliedReceipt,
    required bool hasPlan,
    String? preflightFailureReason,
  }) {
    if (hasAppliedReceipt || !_claimsWriteSuccess(answer)) return answer;
    if (preflightFailureReason != null) {
      return '修改没有写入账本：$preflightFailureReason';
    }
    if (hasPlan) {
      return '修改尚未写入账本，当前仅生成待确认预览。请在计划卡片中核对并确认后再执行。';
    }
    return '修改没有写入账本。请核对计划状态，或重新发起明确的修改请求。';
  }

  bool _claimsWriteSuccess(String answer) {
    final text = answer.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (const ['未写入', '没有写入', '未保存', '没有保存', '未执行', '没有执行']
        .any(text.contains)) {
      return false;
    }
    if (const [
      '已写入',
      '已经写入',
      '写入成功',
      '已保存',
      '已经保存',
      '保存成功',
      '已记账',
      '已经记账',
      '已改成',
      '已改为',
      '修改成功',
      '更新成功',
      'successfullywritten',
      'successfullysaved',
      'hasbeenupdated',
      'hasbeensaved',
      'ihaveupdated',
      'ihavesaved',
    ].any(text.contains)) {
      return true;
    }
    return RegExp(
      r'(已经|我已|已)将.{0,40}(改为|改成|修改为|更新为|保存|写入|记账)',
    ).hasMatch(text);
  }

  bool _shouldCorrectPermissionRequest(
    String answer, {
    required int toolRounds,
    required List<ChatToolObservation> observations,
    required bool hasDraft,
    required bool hasPlan,
  }) {
    if (hasDraft || hasPlan) return false;
    final text = answer.toLowerCase();
    if (const [
      '请明确',
      '哪几笔',
      '哪一笔',
      '请选择',
      '候选',
      '无法确定',
    ].any(text.contains)) {
      return false;
    }
    final asksPermission = const [
      '请允许',
      '允许我',
      '是否要我',
      '要不要我',
      '需要我',
      '我先帮你',
      '我先查',
      '我先查询',
      '确认后我',
      'may i',
      'should i',
      'do you want me',
      'would you like me',
      'let me first',
    ].any(text.contains);
    if (!asksPermission) return false;
    if (toolRounds == 0) return true;
    if (observations.isEmpty) return false;
    final lastTool = observations.last.tool;
    return lastTool.startsWith('get_') ||
        lastTool.startsWith('list_') ||
        lastTool == 'open_transactions';
  }

  String _titleFrom(String value) {
    final compact = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = compact.runes.toList();
    if (runes.length <= 24) return compact;
    return '${String.fromCharCodes(runes.take(24))}…';
  }
}

class _ResumeTurn {
  const _ResumeTurn({
    required this.run,
    required this.settings,
    required this.conversation,
    required this.userMessage,
    required this.history,
    required this.observations,
    required this.pendingPlans,
    required this.invalidPlanNotes,
    required this.unknownWrite,
    required this.continuationCancelled,
  });

  final AiAgentRun run;
  final AiSettings settings;
  final ChatConversation conversation;
  final ChatMessage userMessage;
  final List<ChatMessage> history;
  final List<ChatToolObservation> observations;
  final List<AiActionPlan> pendingPlans;
  final List<String> invalidPlanNotes;
  final bool unknownWrite;
  final bool continuationCancelled;
}

class _LoopBudget {
  const _LoopBudget({
    required this.maxToolRounds,
    required this.maxModelRequests,
    required this.maxAutonomousPlans,
    required this.usedToolRounds,
    required this.usedModelRequests,
    required this.usedAutonomousPlans,
    required this.usedPermissionRetries,
    required this.usedFinalRequests,
  });

  final int maxToolRounds;
  final int maxModelRequests;
  final int maxAutonomousPlans;
  final int usedToolRounds;
  final int usedModelRequests;
  final int usedAutonomousPlans;
  final int usedPermissionRetries;
  final int usedFinalRequests;
}

class _UsageTotals {
  _UsageTotals._(this.promptTokens, this.completionTokens, this.requestBytes);

  factory _UsageTotals.fresh() => _UsageTotals._(0, 0, 0);

  factory _UsageTotals.fromSummary(Map<String, Object?> summary) {
    final raw = summary['usage'];
    if (raw is! Map) return _UsageTotals._(null, null, null);
    int? read(Object? value) => int.tryParse(value?.toString() ?? '');
    return _UsageTotals._(
      read(raw['prompt_tokens']),
      read(raw['completion_tokens']),
      read(raw['request_bytes']),
    );
  }

  int? promptTokens;
  int? completionTokens;
  int? requestBytes;

  void add(AiChatResult result) {
    final prompt = result.promptTokens;
    final completion = result.completionTokens;
    if (promptTokens == null ||
        completionTokens == null ||
        prompt == null ||
        completion == null) {
      promptTokens = null;
      completionTokens = null;
    } else {
      promptTokens = promptTokens! + prompt;
      completionTokens = completionTokens! + completion;
    }
    final bytes = result.requestBytes;
    if (requestBytes == null || bytes == null) {
      requestBytes = null;
    } else {
      requestBytes = requestBytes! + bytes;
    }
  }

  bool get known =>
      promptTokens != null && completionTokens != null && requestBytes != null;

  Map<String, Object?> toJson() => {
        'prompt_tokens': promptTokens,
        'completion_tokens': completionTokens,
        'request_bytes': requestBytes,
        'known': known,
      };

  Map<String, Object?> toUsageJson() => toJson();
}

class _CheckpointCoordinator {
  _CheckpointCoordinator({
    required this.store,
    required this.runId,
    required this.userMessageId,
    required this.usage,
    required this.loop,
  });

  final AiAgentRunStore store;
  final String runId;
  final String userMessageId;
  final _UsageTotals usage;
  final AgentLoop loop;
  int _callSequence = 0;
  int _stepSequence = 0;
  final Map<int, Map<Object, List<_StepIdentity>>> _identities = {};

  _StepIdentity _identityFor(ToolCall call, int modelRequest) {
    final byArguments = _identities.putIfAbsent(
        modelRequest, () => <Object, List<_StepIdentity>>{});
    final identities = byArguments.putIfAbsent(
      call.arguments,
      () => <_StepIdentity>[],
    );
    for (final identity in identities) {
      if (identity.wireId == call.wireId && identity.name == call.name) {
        return identity;
      }
    }
    for (final identity in identities) {
      final base =
          identity.wireId.trim().isEmpty ? call.name : identity.wireId.trim();
      final prefix = '$base#retry';
      if (call.name == identity.name &&
          call.wireId.startsWith(prefix) &&
          RegExp(r'^\d+$').hasMatch(call.wireId.substring(prefix.length))) {
        return identity;
      }
    }
    final identity = _StepIdentity(
      ++_callSequence,
      call.wireId,
      call.name,
    );
    identities.add(identity);
    return identity;
  }

  String dispatchStepKey(ToolCall call, {required int modelRequest}) {
    final identity = _identityFor(call, modelRequest);
    final key = 'r$modelRequest-${identity.id}-${++_stepSequence}';
    identity.lastStepKey = key;
    return key;
  }

  String stepKeyFor(ToolCall call, {required int modelRequest}) {
    final identity = _identityFor(call, modelRequest);
    return identity.lastStepKey ??
        dispatchStepKey(call, modelRequest: modelRequest);
  }

  Future<AiAgentStepReservation?> reserve({
    required String stepKey,
    required ToolCall call,
  }) {
    return store.reserveStep(
      runId: runId,
      stepKey: stepKey,
      toolName: call.name,
      arguments: call.arguments,
      consumeRequest: false,
    );
  }

  Future<bool> reserveAutonomousPlan() {
    return store.reserveAutonomousPlan(runId: runId);
  }

  Future<bool> saveEventSequence(
    int sequence, {
    required int remainingRequests,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final run = await store.loadRun(runId);
      if (run == null) return false;
      final saved = _positiveInt(run.taskSummary['event_sequence']) ?? 0;
      final previousLoop = run.taskSummary['loop'];
      final loopSummary = previousLoop is Map
          ? Map<String, Object?>.from(previousLoop)
          : <String, Object?>{};
      loopSummary['permission_retries'] = loop.permissionRetries;
      loopSummary['final_requests'] = loop.finalRequests;
      final updated = await store.updateCheckpoint(
        runId: runId,
        expectedRevision: run.revision,
        remainingRequests: remainingRequests,
        taskSummary: {
          ...run.taskSummary,
          'event_sequence': sequence > saved ? sequence : saved,
          'usage': usage.toJson(),
          'loop': loopSummary,
        },
      );
      if (updated) return true;
    }
    return false;
  }

  int? _positiveInt(Object? value) {
    final parsed = int.tryParse(value?.toString() ?? '');
    return parsed == null || parsed < 0 ? null : parsed;
  }
}

class _StepIdentity {
  _StepIdentity(this.id, this.wireId, this.name);

  final int id;
  final String wireId;
  final String name;
  String? lastStepKey;
}

class _AwaitingConfirmation implements Exception {
  const _AwaitingConfirmation();
}

class _StreamedAnswerGuard {
  final StringBuffer _received = StringBuffer();
  int _emitted = 0;
  bool blocked = false;

  String? add(String delta) {
    _received.write(delta);
    final text = _received.toString();
    if (_looksLikeWriteClaim(text)) {
      blocked = true;
      return null;
    }
    // Keep a short tail so a write claim split across chunks is never emitted.
    final safeEnd = text.length > 12 ? text.length - 12 : 0;
    if (safeEnd <= _emitted) return null;
    final safe = text.substring(_emitted, safeEnd);
    _emitted = safeEnd;
    return safe;
  }

  String? flush() {
    if (blocked) return null;
    final text = _received.toString();
    if (_emitted >= text.length) return null;
    final tail = text.substring(_emitted);
    _emitted = text.length;
    return tail;
  }

  bool _looksLikeWriteClaim(String text) {
    final normalized = text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    return const [
          '已写入',
          '已经写入',
          '写入成功',
          '已保存',
          '已经保存',
          '保存成功',
          '已记账',
          '已经记账',
          '修改成功',
          '更新成功',
          '已改为',
          '已改成',
          'successfullywritten',
          'successfullysaved',
          'hasbeenupdated',
          'hasbeensaved',
        ].any(normalized.contains) ||
        RegExp(
          r'(已经|我已|已)(将|把).{0,40}(改为|改成|修改为|更新为|保存|写入|记账)',
        ).hasMatch(normalized) ||
        RegExp(
          r'(已经|我已|已)(改|保存|写入|记账|更新)',
        ).hasMatch(normalized);
  }
}

class _RunStopped implements Exception {
  const _RunStopped();
}

class _IntentPlanAdapter
    implements
        AiActionPlanLike,
        AiActionPlanPolicyView,
        AiActionPlanComplexityView {
  const _IntentPlanAdapter(this.plan);

  final AiActionPlan plan;

  @override
  String get typeWireName => plan.type.wireName;

  @override
  String get typeName => plan.type.name;

  @override
  int get targetCount => plan.targetCount;

  @override
  bool get isDestructive => plan.type.isDestructive;

  @override
  int get amountMinor => plan.safetyAmountMinor;

  @override
  Set<String> get entityNames => {
        if (plan.operations.isNotEmpty) 'transaction',
        for (final operation in plan.dataOperations) operation.entity.name,
      };

  @override
  Set<String> get transactionKinds {
    final kinds = <String>{};
    for (final operation in plan.dataOperations) {
      final kind = operation.after['kind']?.toString();
      if (kind != null && kind.isNotEmpty) kinds.add(kind);
    }
    if (plan.type == AiActionType.createTransaction &&
        plan.dataOperations.length == 1) {
      final kind = plan.dataOperations.single.after['kind']?.toString();
      if (kind != null && kind.isNotEmpty) kinds.add(kind);
    }
    return kinds;
  }
}
