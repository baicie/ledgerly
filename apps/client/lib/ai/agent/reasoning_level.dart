/// User-visible reasoning budget for one chat turn.
///
/// Reasoning levels never relax the client-side write policy. They only
/// influence the model effort hint, the tool-round budget and the local
/// validation depth.
enum AiReasoningLevel {
  fast,
  balanced,
  deep,
  strict;

  static const defaultLevel = AiReasoningLevel.balanced;

  String get label => switch (this) {
        fast => '快速',
        balanced => '标准',
        deep => '深入',
        strict => '严谨',
      };

  String get englishLabel => switch (this) {
        fast => 'Fast',
        balanced => 'Balanced',
        deep => 'Deep',
        strict => 'Strict',
      };

  String get subtitle => switch (this) {
        fast => '简单查询、单笔草稿和明确的小修改，优先降低延迟。',
        balanced => '日常记账的默认等级，兼顾速度和校验。',
        deep => '多条件查询、批量修改和复杂交易。',
        strict => '高金额、复杂分录和跨实体计划，增加计划预检。',
      };

  int get maxToolRounds => switch (this) {
        fast => 4,
        balanced => 8,
        deep => 12,
        strict => 12,
      };

  Duration get timeout => switch (this) {
        fast => const Duration(seconds: 8),
        balanced => const Duration(seconds: 15),
        deep => const Duration(seconds: 30),
        strict => const Duration(seconds: 45),
      };

  bool get runsPlanPreflight => this == strict;

  bool get allowsComplexBatch => this != fast;

  String? get responsesEffort => switch (this) {
        fast => 'minimal',
        balanced => 'medium',
        deep => 'high',
        strict => 'xhigh',
      };

  String? get chatReasoningEffort => switch (this) {
        fast => 'low',
        balanced => 'medium',
        deep => 'high',
        strict => 'high',
      };

  bool get deepSeekThinking => switch (this) {
        fast => false,
        balanced => true,
        deep => true,
        strict => true,
      };

  static AiReasoningLevel tryParse(String? raw) {
    for (final level in values) {
      if (level.name == raw) return level;
    }
    return defaultLevel;
  }
}

/// Provider-specific reasoning hints. The client falls back to prompt-level
/// constraints when a provider does not support the parameter.
class AiReasoningWireMapping {
  const AiReasoningWireMapping({
    required this.responsesEffort,
    required this.chatReasoningEffort,
    required this.deepSeekThinking,
  });

  factory AiReasoningWireMapping.forLevel(AiReasoningLevel level) {
    return AiReasoningWireMapping(
      responsesEffort: level.responsesEffort,
      chatReasoningEffort: level.chatReasoningEffort,
      deepSeekThinking: level.deepSeekThinking,
    );
  }

  final String? responsesEffort;
  final String? chatReasoningEffort;
  final bool deepSeekThinking;
}
