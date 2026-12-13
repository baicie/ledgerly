import '../chat/turn_intent.dart';

export '../chat/turn_intent.dart'
    show
        AiActionPlanLike,
        AiActionPlanPolicyView,
        AiContinuationContext,
        AiPolicyDecision,
        AiPolicyLimits,
        AiRiskLevel,
        ActionPolicy,
        TurnIntent,
        TurnIntentClassifier,
        TurnIntentHistoryEntry,
        TurnIntentKind,
        TurnIntentRole;

/// Public agent-facing view of the locally classified user intent.
enum AiTurnIntent {
  read,
  preview,
  write,
  destructive,
  continuation,
  memorySave,
  memoryForget,
  clarify,
  hypothetical,
}

extension TurnIntentAgentView on TurnIntent {
  AiTurnIntent get agentIntent {
    if (hypothetical) return AiTurnIntent.hypothetical;
    return switch (kind) {
      TurnIntentKind.read => AiTurnIntent.read,
      TurnIntentKind.preview => AiTurnIntent.preview,
      TurnIntentKind.write => AiTurnIntent.write,
      TurnIntentKind.destructive => AiTurnIntent.destructive,
      TurnIntentKind.continuation => AiTurnIntent.continuation,
      TurnIntentKind.memorySave => AiTurnIntent.memorySave,
      TurnIntentKind.memoryForget => AiTurnIntent.memoryForget,
      TurnIntentKind.clarify => AiTurnIntent.clarify,
      TurnIntentKind.hypothetical => AiTurnIntent.hypothetical,
    };
  }
}
