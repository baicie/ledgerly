import 'reasoning_level.dart';

/// Per-turn loop budget shared by the chat service and policy layer.
///
/// The loop owns no conversation state and performs no I/O. It makes the
/// otherwise implicit tool-round, permission-retry and autonomous-plan limits
/// testable in isolation.
class AgentLoop {
  AgentLoop({
    required this.reasoningLevel,
    int? maxToolRounds,
    this.maxPermissionRetries = 2,
    int? maxAutonomousPlans,
  })  : maxToolRounds = maxToolRounds ?? reasoningLevel.maxToolRounds,
        maxAutonomousPlans = maxAutonomousPlans ?? 3;

  final AiReasoningLevel reasoningLevel;
  final int maxToolRounds;
  final int maxPermissionRetries;
  final int maxAutonomousPlans;

  int _toolRounds = 0;
  int _permissionRetries = 0;
  int _autonomousPlans = 0;

  int get toolRounds => _toolRounds;
  int get permissionRetries => _permissionRetries;
  int get autonomousPlans => _autonomousPlans;
  int get remainingToolRounds =>
      (maxToolRounds - _toolRounds).clamp(0, maxToolRounds);

  bool get forceFinal => _toolRounds >= maxToolRounds;

  bool tryConsumeToolRound() {
    if (forceFinal) return false;
    _toolRounds += 1;
    return true;
  }

  bool tryPermissionRetry() {
    if (_permissionRetries >= maxPermissionRetries) return false;
    _permissionRetries += 1;
    return true;
  }

  bool tryAutonomousPlan() {
    if (_autonomousPlans >= maxAutonomousPlans) return false;
    _autonomousPlans += 1;
    return true;
  }
}
