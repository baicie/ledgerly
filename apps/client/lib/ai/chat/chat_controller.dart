import 'package:flutter/foundation.dart';

import '../agent/agent_loop.dart';
import '../agent/agent_run.dart';
import '../agent/reasoning_level.dart';
import '../ai_models.dart';
import 'action_plan.dart';
import 'chat_models.dart';
import 'chat_repository.dart';
import 'chat_service.dart';

class ChatController extends ChangeNotifier {
  ChatController({
    required ChatRepository chatRepository,
    required ChatService chatService,
    required this.bookId,
    AiAgentRunStore? runStore,
    DateTime Function()? clock,
  })  : _chats = chatRepository,
        _service = chatService,
        _runs = runStore,
        _clock = clock ?? DateTime.now;

  final ChatRepository _chats;
  final ChatService _service;
  final AiAgentRunStore? _runs;
  final String bookId;
  final DateTime Function() _clock;

  ChatConversation? _conversation;
  List<ChatConversation> _conversations = const [];
  List<ChatMessage> _messages = const [];
  ChatMessage? _optimisticUserMessage;
  bool _loading = true;
  bool _sending = false;
  bool _stopping = false;
  String? _error;
  bool _disposed = false;
  int _loadGeneration = 0;
  AiReasoningLevel? _activeReasoningLevel;
  RunStopSignal? _activeStopSignal;
  final RunEventGuard _eventGuard = RunEventGuard();
  RunEvent? _lastRunEvent;
  List<RunEvent> _runEvents = const [];
  String _streamingAnswer = '';
  AiAgentRun? _resumableRun;
  bool _refreshingRun = false;
  bool _hasPendingPlan = false;
  final Set<String> _continuedPlanIds = {};

  ChatConversation? get conversation => _conversation;
  List<ChatConversation> get conversations => _conversations;
  List<ChatMessage> get messages {
    final optimistic = _optimisticUserMessage;
    return optimistic == null ? _messages : [..._messages, optimistic];
  }

  List<ChatMessage> get visibleMessages => [
        for (final message in messages)
          if (message.role == ChatMessageRole.user ||
              message.role == ChatMessageRole.assistant)
            message,
      ];

  bool get loading => _loading;
  bool get sending => _sending;
  bool get stopping => _stopping;
  String? get error => _error;

  /// Reasoning level captured when the current turn was sent.
  AiReasoningLevel? get activeReasoningLevel => _activeReasoningLevel;
  RunEvent? get lastRunEvent => _lastRunEvent;
  List<RunEvent> get runEvents => List.unmodifiable(_runEvents);
  String get streamingAnswer => _streamingAnswer;
  AiAgentRun? get resumableRun => _resumableRun;
  bool get canResume => !_sending && _resumableRun?.isResumable == true;

  /// A waiting plan must be confirmed or cancelled, not resumed as a query.
  /// Applied, cancelled, expired, or stale plans no longer block continuation.
  bool get canContinueTask => canResume && !_hasPendingPlan;

  bool get waitingForConfirmation => !_sending && _hasPendingPlan;

  bool get showRunProgress {
    final phase = _lastRunEvent?.phase;
    return _sending ||
        waitingForConfirmation ||
        canContinueTask ||
        phase == RunEventPhase.failed ||
        phase == RunEventPhase.paused;
  }

  bool get refreshingRun => _refreshingRun;

  Future<void> refreshResumableRun() async {
    _refreshingRun = true;
    _emit();
    try {
      await _loadResumableRun();
    } finally {
      _refreshingRun = false;
      _emit();
    }
  }

  Future<void> initialize({String? preferredConversationId}) async {
    final generation = ++_loadGeneration;
    _resetRunState();
    _resumableRun = null;
    _continuedPlanIds.clear();
    _loading = true;
    _emit();
    try {
      final conversations = await _chats.listConversations(bookId);
      if (_disposed || generation != _loadGeneration) return;
      _conversations = conversations;
      final selectedId = preferredConversationId ??
          (_conversations.isEmpty ? null : _conversations.first.id);
      ChatConversation? conversation;
      List<ChatMessage> messages = const [];
      if (selectedId != null) {
        conversation = await _chats.conversation(selectedId, bookId: bookId);
        if (_disposed || generation != _loadGeneration) return;
        if (conversation != null) {
          messages = await _chats.messages(conversation.id);
        }
      }
      if (_disposed || generation != _loadGeneration) return;
      _conversation = conversation;
      _messages = messages;
      await _loadResumableRun();
      _error = null;
    } catch (error) {
      if (_disposed || generation != _loadGeneration) return;
      _error = error.toString();
    } finally {
      if (!_disposed && generation == _loadGeneration) {
        _loading = false;
        _emit();
      }
    }
  }

  void startNewConversation() {
    if (_sending) return;
    _loadGeneration += 1;
    _loading = false;
    _conversation = null;
    _messages = const [];
    _resetRunState();
    _resumableRun = null;
    _continuedPlanIds.clear();
    _optimisticUserMessage = null;
    _error = null;
    _emit();
  }

  Future<void> selectConversation(String conversationId) async {
    if (_sending || _conversation?.id == conversationId) return;
    final generation = ++_loadGeneration;
    _resetRunState();
    _resumableRun = null;
    _loading = true;
    _error = null;
    _emit();
    try {
      final conversation = await _chats.conversation(
        conversationId,
        bookId: bookId,
      );
      if (_disposed || generation != _loadGeneration) return;
      if (conversation == null) {
        throw const ChatException('会话不存在，或不属于当前账本。');
      }
      final messages = await _chats.messages(conversation.id);
      if (_disposed || generation != _loadGeneration) return;
      _conversation = conversation;
      _messages = messages;
      await _loadResumableRun();
    } catch (error) {
      if (_disposed || generation != _loadGeneration) return;
      _error = error.toString();
    } finally {
      if (!_disposed && generation == _loadGeneration) {
        _loading = false;
        _emit();
      }
    }
  }

  Future<ChatTurnResult?> send({
    required String text,
    required AiSettings settings,
    ChatPageContext? pageContext,
  }) async {
    final question = text.trim();
    if (question.isEmpty || _sending) return null;
    final lockedSettings = settings;
    _sending = true;
    _stopping = false;
    _activeReasoningLevel = lockedSettings.reasoningLevel;
    _error = null;
    _eventGuard.reset();
    _lastRunEvent = null;
    _runEvents = const [];
    _streamingAnswer = '';
    _hasPendingPlan = false;
    final stopSignal = RunStopSignal();
    _activeStopSignal = stopSignal;
    _optimisticUserMessage = ChatMessage(
      id: 'optimistic-${_clock().microsecondsSinceEpoch}',
      conversationId: _conversation?.id ?? '',
      role: ChatMessageRole.user,
      content: question,
      createdAt: _clock().toUtc(),
    );
    _emit();
    try {
      final result = await _service.sendMessage(
        bookId: bookId,
        text: question,
        settings: lockedSettings,
        conversationId: _conversation?.id,
        pageContext: pageContext,
        onEvent: (event) => _handleRunEvent(event, stopSignal),
        stopSignal: stopSignal,
      );
      if (_disposed) return result;
      _conversation = result.conversation;
      _messages = await _chats.messages(result.conversation.id);
      if (_disposed) return result;
      _optimisticUserMessage = null;
      await _refreshConversationList();
      return result;
    } on ChatRunStoppedException catch (error) {
      if (_disposed) return null;
      _optimisticUserMessage = null;
      _error = null;
      await _reloadConversationAfterStop(error.conversationId);
      return null;
    } catch (error) {
      if (_disposed) return null;
      _optimisticUserMessage = null;
      _error = error.toString();
      final conversationId =
          error is ChatException ? error.conversationId : null;
      if (conversationId != null) {
        try {
          _conversation =
              await _chats.conversation(conversationId, bookId: bookId);
          if (_disposed) return null;
          if (_conversation != null) {
            _messages = await _chats.messages(conversationId);
            if (_disposed) return null;
            await _refreshConversationList();
          }
        } catch (_) {}
      }
      return null;
    } finally {
      if (identical(_activeStopSignal, stopSignal)) {
        _activeStopSignal = null;
      }
      _sending = false;
      _stopping = false;
      _activeReasoningLevel = null;
      _optimisticUserMessage = null;
      if (!_disposed) await _loadResumableRun();
      _emit();
    }
  }

  Future<ChatTurnResult?> resume({
    required AiSettings settings,
    ChatPageContext? pageContext,
  }) async {
    if (_sending) return null;
    final run = _resumableRun ??
        (await _runs?.activeRunForConversation(
          conversationId: _conversation?.id ?? '',
          bookId: bookId,
        ));
    if (run == null || _conversation?.id != run.conversationId) return null;
    final pending = await _runHasPendingPlan(run);
    if (_disposed || _conversation?.id != run.conversationId) return null;
    _hasPendingPlan = pending;
    if (pending) return null;
    return _runExisting(
      settings: settings,
      reasoningLevel: run.reasoningLevel,
      action: (signal, onEvent) => _service.resumeRun(
        bookId: bookId,
        runId: run.id,
        settings: settings,
        pageContext: pageContext,
        onEvent: onEvent,
        stopSignal: signal,
      ),
    );
  }

  Future<ChatTurnResult?> continueAfterConfirmation({
    required String planId,
    required AiSettings settings,
    ChatPageContext? pageContext,
  }) async {
    if (_sending || !_continuedPlanIds.add(planId)) return null;
    final runs = _runs;
    final conversation = _conversation;
    if (runs == null || conversation == null) {
      _continuedPlanIds.remove(planId);
      return null;
    }
    late final AiAgentRun boundRun;
    try {
      final run = await runs.activeRunForConversation(
        conversationId: conversation.id,
        bookId: bookId,
      );
      if (run == null ||
          _disposed ||
          _sending ||
          _conversation?.id != conversation.id ||
          run.bookId != bookId ||
          run.conversationId != conversation.id) {
        _continuedPlanIds.remove(planId);
        return null;
      }
      final steps = await runs.stepsForRun(run.id);
      if (_disposed ||
          _sending ||
          _conversation?.id != conversation.id ||
          !steps.any((step) => step.planId == planId)) {
        _continuedPlanIds.remove(planId);
        return null;
      }
      boundRun = run;
    } catch (_) {
      _continuedPlanIds.remove(planId);
      return null;
    }
    _resumableRun = boundRun;
    return _runExisting(
      settings: settings,
      reasoningLevel: boundRun.reasoningLevel,
      action: (signal, onEvent) async {
        try {
          return await _service.continueAfterConfirmation(
            bookId: bookId,
            planId: planId,
            settings: settings,
            pageContext: pageContext,
            onEvent: onEvent,
            stopSignal: signal,
          );
        } catch (_) {
          _continuedPlanIds.remove(planId);
          rethrow;
        }
      },
    );
  }

  Future<ChatTurnResult?> _runExisting({
    required AiSettings settings,
    AiReasoningLevel? reasoningLevel,
    required Future<ChatTurnResult?> Function(
      RunStopSignal signal,
      RunEventSink onEvent,
    ) action,
  }) async {
    if (_sending) return null;
    _sending = true;
    _stopping = false;
    _activeReasoningLevel = reasoningLevel ?? settings.reasoningLevel;
    _error = null;
    _eventGuard.reset();
    _lastRunEvent = null;
    _runEvents = const [];
    _streamingAnswer = '';
    _hasPendingPlan = false;
    final stopSignal = RunStopSignal();
    _activeStopSignal = stopSignal;
    _emit();
    try {
      final result = await action(
        stopSignal,
        (event) => _handleRunEvent(event, stopSignal),
      );
      if (_disposed) return result;
      if (result != null) {
        _conversation = result.conversation;
        _messages = await _chats.messages(result.conversation.id);
        if (_disposed) return result;
        await _refreshConversationList();
        _resumableRun = null;
      }
      return result;
    } on ChatRunStoppedException catch (error) {
      if (_disposed) return null;
      await _reloadConversationAfterStop(error.conversationId);
      return null;
    } catch (error) {
      if (_disposed) return null;
      _error = error.toString();
      return null;
    } finally {
      if (identical(_activeStopSignal, stopSignal)) {
        _activeStopSignal = null;
      }
      _sending = false;
      _stopping = false;
      _activeReasoningLevel = null;
      if (!_disposed) await _loadResumableRun();
      _emit();
    }
  }

  void stop() {
    final signal = _activeStopSignal;
    if (!_sending || signal == null || signal.isStopped) return;
    _stopping = true;
    signal.stop();
    _emit();
  }

  void pause() => stop();

  Future<void> _reloadConversationAfterStop(String? conversationId) async {
    if (conversationId == null) return;
    try {
      _conversation = await _chats.conversation(conversationId, bookId: bookId);
      if (_conversation != null) {
        _messages = await _chats.messages(conversationId);
        await _refreshConversationList();
      }
    } catch (_) {}
  }

  void _handleRunEvent(RunEvent event, RunStopSignal signal) {
    if (_disposed || !identical(_activeStopSignal, signal)) return;
    final accepted = _eventGuard.accept(event);
    if (accepted == null) return;
    _lastRunEvent = accepted;
    _runEvents = [..._runEvents, accepted];
    if (accepted.phase == RunEventPhase.answerDelta &&
        accepted.publicMessage != null) {
      _streamingAnswer += accepted.publicMessage!;
    }
    if (accepted.phase == RunEventPhase.stopping) {
      _stopping = true;
    }
    _emit();
  }

  Future<void> deleteCurrentConversation() async {
    final current = _conversation;
    if (current == null || _sending) return;
    await _chats.deleteConversation(conversationId: current.id, bookId: bookId);
    _conversation = null;
    _messages = const [];
    _resetRunState();
    _resumableRun = null;
    _continuedPlanIds.clear();
    _error = null;
    await _refreshConversationList();
    _emit();
  }

  Future<void> clearAllConversations() async {
    if (_sending) return;
    await _chats.clearBook(bookId);
    _conversation = null;
    _messages = const [];
    _conversations = const [];
    _resetRunState();
    _resumableRun = null;
    _continuedPlanIds.clear();
    _error = null;
    _emit();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    _emit();
  }

  Future<void> _refreshConversationList() async {
    final conversations = await _chats.listConversations(bookId);
    if (_disposed) return;
    _conversations = conversations;
  }

  Future<void> _loadResumableRun() async {
    final runs = _runs;
    final conversation = _conversation;
    if (runs == null || conversation == null) {
      _resumableRun = null;
      _hasPendingPlan = false;
      return;
    }
    try {
      final run = await runs.activeRunForConversation(
        conversationId: conversation.id,
        bookId: bookId,
      );
      if (_disposed || _conversation?.id != conversation.id) return;
      final pending = run == null ? false : await _runHasPendingPlan(run);
      if (_disposed || _conversation?.id != conversation.id) return;
      _resumableRun = run;
      _hasPendingPlan = pending;
    } catch (_) {
      if (_disposed || _conversation?.id != conversation.id) return;
      _resumableRun = null;
      _hasPendingPlan = false;
    }
  }

  Future<bool> _runHasPendingPlan(AiAgentRun run) async {
    final runs = _runs;
    if (runs == null) {
      return run.status == AiAgentRunStatus.awaitingConfirmation;
    }
    try {
      final steps = await runs.stepsForRun(run.id);
      if (steps.isEmpty &&
          run.status == AiAgentRunStatus.awaitingConfirmation) {
        return true;
      }
      for (final step in steps) {
        if (step.planId == null) {
          if (step.status == AiAgentStepStatus.awaitingConfirmation) {
            return true;
          }
          continue;
        }
        final stepKey = step.stepKey;
        if (stepKey == null) return true;
        final outcome = await runs.stepOutcome(
          runId: run.id,
          stepKey: stepKey,
        );
        final status = outcome?.planStatus;
        if (status == null ||
            status == AiActionPlanStatus.prepared ||
            status == AiActionPlanStatus.awaitingConfirmation ||
            status == AiActionPlanStatus.executing) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  void _resetRunState() {
    _eventGuard.reset();
    _lastRunEvent = null;
    _runEvents = const [];
    _streamingAnswer = '';
    _stopping = false;
    _hasPendingPlan = false;
  }

  void _emit() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final signal = _activeStopSignal;
    _activeStopSignal = null;
    signal?.stop();
    super.dispose();
  }
}
