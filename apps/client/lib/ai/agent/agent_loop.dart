import 'dart:async';

import 'reasoning_level.dart';

sealed class ModelStep {
  const ModelStep();
}

final class ToolBatch extends ModelStep {
  const ToolBatch(this.calls);

  final List<ToolCall> calls;
}

final class FinalAnswer extends ModelStep {
  const FinalAnswer(this.text);

  final String text;
}

typedef ToolCall = ({
  String wireId,
  String name,
  Map<String, dynamic> arguments,
});

typedef RunEvent = ({
  String runId,
  int sequence,
  String phase,
  String? tool,
  int used,
  int limit,
  String? publicMessage,
});

typedef RunEventSink = void Function(RunEvent event);

abstract final class RunEventPhase {
  static const started = 'started';
  static const deciding = 'deciding';
  static const toolStarted = 'toolStarted';
  static const toolFinished = 'toolFinished';
  static const preflight = 'preflight';
  static const awaitingConfirmation = 'awaitingConfirmation';
  static const applied = 'applied';
  static const replanning = 'replanning';
  static const answerDelta = 'answerDelta';
  static const stopping = 'stopping';
  static const paused = 'paused';
  static const failed = 'failed';
  static const completed = 'completed';
}

const terminalRunPhases = {
  RunEventPhase.paused,
  RunEventPhase.failed,
  RunEventPhase.completed,
};

bool isTerminalRunPhase(String phase) => terminalRunPhases.contains(phase);

/// Cooperative stop signal for one chat run.
///
/// The loop checks it before dispatching a new step. Transport adapters can
/// also listen to [whenStopped] or [addListener] to cancel in-flight requests.
class RunStopSignal {
  bool _stopped = false;
  final Set<void Function()> _listeners = {};
  Completer<void>? _completer;

  bool get isStopped => _stopped;

  Future<void> get whenStopped {
    if (_stopped) return Future.value();
    return (_completer ??= Completer<void>()).future;
  }

  void addListener(void Function() listener) {
    if (_stopped) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    final completer = _completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    for (final listener in listeners) {
      listener();
    }
  }
}

/// Filters progress events before they reach the controller or UI.
///
/// Events from another run, duplicate or out-of-order sequences, and any event
/// arriving after a terminal phase are ignored.
class RunEventGuard {
  String? _runId;
  int _lastSequence = -1;
  bool _terminal = false;

  String? get runId => _runId;
  bool get isTerminal => _terminal;

  void reset() {
    _runId = null;
    _lastSequence = -1;
    _terminal = false;
  }

  RunEvent? accept(RunEvent event) {
    if (_terminal) return null;
    final currentRunId = _runId;
    if (currentRunId == null) {
      _runId = event.runId;
    } else if (currentRunId != event.runId) {
      return null;
    }
    if (event.sequence <= _lastSequence) return null;
    _lastSequence = event.sequence;
    if (isTerminalRunPhase(event.phase)) _terminal = true;
    return event;
  }
}

/// Per-turn loop budget and progress state shared by the chat service and
/// policy layer.
///
/// The loop owns no conversation state and performs no I/O. It makes the
/// otherwise implicit tool-call, permission-retry, autonomous-plan, model
/// request and event limits testable in isolation.
class AgentLoop {
  AgentLoop({
    required AiReasoningLevel reasoningLevel,
    int? maxToolRounds,
    int maxPermissionRetries = 2,
    int? maxAutonomousPlans,
    int? maxModelRequests,
    String? runId,
    RunStopSignal? stopSignal,
    RunEventSink? onEvent,
    int initialToolRounds = 0,
    int initialPermissionRetries = 0,
    int initialAutonomousPlans = 0,
    int initialModelRequests = 0,
    int initialFinalRequests = 0,
    int initialSequence = 0,
    bool initiallyTerminal = false,
  }) : this._(
          reasoningLevel: reasoningLevel,
          maxToolRounds: maxToolRounds ?? reasoningLevel.maxToolRounds,
          maxPermissionRetries: maxPermissionRetries,
          maxAutonomousPlans: maxAutonomousPlans ?? 3,
          maxModelRequests: maxModelRequests,
          runId: runId,
          stopSignal: stopSignal,
          onEvent: onEvent,
          initialToolRounds: initialToolRounds,
          initialPermissionRetries: initialPermissionRetries,
          initialAutonomousPlans: initialAutonomousPlans,
          initialModelRequests: initialModelRequests,
          initialFinalRequests: initialFinalRequests,
          initialSequence: initialSequence,
          initiallyTerminal: initiallyTerminal,
        );

  AgentLoop._({
    required this.reasoningLevel,
    required this.maxToolRounds,
    required this.maxPermissionRetries,
    required this.maxAutonomousPlans,
    int? maxModelRequests,
    String? runId,
    RunStopSignal? stopSignal,
    RunEventSink? onEvent,
    int initialToolRounds = 0,
    int initialPermissionRetries = 0,
    int initialAutonomousPlans = 0,
    int initialModelRequests = 0,
    int initialFinalRequests = 0,
    int initialSequence = 0,
    bool initiallyTerminal = false,
  })  : maxModelRequests =
            maxModelRequests ?? (maxToolRounds < 0 ? 4 : maxToolRounds + 4),
        runId = runId ?? 'run-local',
        stopSignal = stopSignal ?? RunStopSignal(),
        _onEvent = onEvent {
    _toolRounds = initialToolRounds < 0 ? 0 : initialToolRounds;
    _permissionRetries =
        initialPermissionRetries < 0 ? 0 : initialPermissionRetries;
    _autonomousPlans = initialAutonomousPlans < 0 ? 0 : initialAutonomousPlans;
    _modelRequests = initialModelRequests < 0 ? 0 : initialModelRequests;
    _finalRequests = initialFinalRequests < 0 ? 0 : initialFinalRequests;
    _sequence = initialSequence < 0 ? 0 : initialSequence;
    _terminal = initiallyTerminal;
  }

  final AiReasoningLevel reasoningLevel;
  final int maxToolRounds;
  final int maxPermissionRetries;
  final int maxAutonomousPlans;
  final int maxModelRequests;
  final String runId;
  final RunStopSignal stopSignal;
  final RunEventSink? _onEvent;

  int _toolRounds = 0;
  int _permissionRetries = 0;
  int _autonomousPlans = 0;
  int _modelRequests = 0;
  int _finalRequests = 0;
  int _sequence = 0;
  bool _terminal = false;

  int get toolRounds => _toolRounds;
  int get permissionRetries => _permissionRetries;
  int get autonomousPlans => _autonomousPlans;
  int get modelRequests => _modelRequests;
  int get finalRequests => _finalRequests;
  int get nextSequence => _sequence;
  int get remainingToolRounds =>
      (maxToolRounds - _toolRounds).clamp(0, maxToolRounds);
  int get remainingModelRequests =>
      (maxModelRequests - _modelRequests).clamp(0, maxModelRequests);
  int get remainingAutonomousPlans =>
      (maxAutonomousPlans - _autonomousPlans).clamp(0, maxAutonomousPlans);
  bool get forceFinal => _toolRounds >= maxToolRounds;
  bool get toolsDisabled => forceFinal;
  bool get isStopped => stopSignal.isStopped;
  bool get isTerminal => _terminal;

  /// Reserves one tool slot for each call that will actually be dispatched.
  ///
  /// The whole group is rejected when the remaining budget is insufficient.
  bool tryReserveToolCalls(int count) {
    if (count <= 0) return false;
    if (isStopped || _terminal) return false;
    if (forceFinal) return false;
    if (_toolRounds + count > maxToolRounds) return false;
    _toolRounds += count;
    return true;
  }

  bool tryConsumeToolRound() => tryReserveToolCalls(1);

  bool tryPermissionRetry() {
    if (isStopped || _terminal) return false;
    if (_permissionRetries >= maxPermissionRetries) return false;
    _permissionRetries += 1;
    return true;
  }

  bool tryAutonomousPlan() {
    if (isStopped || _terminal) return false;
    if (_autonomousPlans >= maxAutonomousPlans) return false;
    _autonomousPlans += 1;
    return true;
  }

  /// Reserves one model decision. When the tool budget is exhausted, only one
  /// final-only request with tools disabled is allowed.
  bool tryBeginModelRequest() {
    if (isStopped || _terminal) return false;
    if (_modelRequests >= maxModelRequests) return false;
    if (forceFinal) {
      if (_finalRequests >= 1) return false;
      _finalRequests += 1;
    }
    _modelRequests += 1;
    return true;
  }

  /// Emits a sequenced progress event. Events after a terminal phase are
  /// ignored so late callbacks cannot reopen or append to a finished run.
  RunEvent? emitEvent(
    String phase, {
    String? tool,
    String? publicMessage,
    int? used,
    int? limit,
  }) {
    if (_terminal) return null;
    final event = (
      runId: runId,
      sequence: _sequence++,
      phase: phase,
      tool: tool,
      used: used ?? _toolRounds,
      limit: limit ?? maxToolRounds,
      publicMessage: publicMessage,
    );
    if (isTerminalRunPhase(phase)) _terminal = true;
    final sink = _onEvent;
    if (sink != null) {
      try {
        sink(event);
      } catch (_) {
        // A progress listener must never break the local execution loop.
      }
    }
    return event;
  }
}
