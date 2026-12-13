import '../ai_models.dart';
import '../chat/turn_intent.dart';

export '../chat/turn_intent.dart'
    show
        AiActionPlanLike,
        AiActionPlanPolicyView,
        AiPolicyDecision,
        AiPolicyLimits,
        AiRiskLevel,
        ActionPolicy;

/// Converts persisted [AiAutonomousPolicy] values into the immutable limits
/// consumed by the pure [ActionPolicy] decision engine.
AiPolicyLimits policyLimitsFromSettings(AiAutonomousPolicy policy) {
  return AiPolicyLimits(
    maxTargets: policy.safeMaxTargets,
    maxAmountMinor: _intMinor(policy.maxAmount),
    maxPlansPerTurn: policy.safeMaxPlansPerTurn,
    requireBiometricAboveMinor: _intMinor(policy.biometricAmount),
    allowCreateTransaction: policy.allowCreateTransaction,
    allowUpdateTransaction: policy.allowUpdateTransaction,
    allowUpdateBudget: policy.allowUpdateBudget,
    allowUpdateCategory: policy.allowUpdateCategory,
    allowUpdateAccount: policy.allowUpdateAccount,
  );
}

int _intMinor(BigInt value) {
  if (value > BigInt.from(0x7fffffffffffffff)) {
    return 0x7fffffffffffffff;
  }
  return value.toInt();
}
