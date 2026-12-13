import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_intent.dart';
import 'package:ledgerly_client/ai/agent/agent_loop.dart';
import 'package:ledgerly_client/ai/agent/agent_policy.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';

void main() {
  group('reasoning levels', () {
    test('map budgets and provider hints', () {
      expect(AiReasoningLevel.fast.maxToolRounds, 4);
      expect(AiReasoningLevel.balanced.maxToolRounds, 8);
      expect(AiReasoningLevel.deep.maxToolRounds, 12);
      expect(AiReasoningLevel.strict.runsPlanPreflight, isTrue);
      expect(AiReasoningLevel.fast.deepSeekThinking, isFalse);
      expect(AiReasoningLevel.balanced.responsesEffort, 'medium');
      expect(AiReasoningLevel.strict.responsesEffort, 'xhigh');
      expect(AiReasoningLevel.tryParse('deep'), AiReasoningLevel.deep);
      expect(AiReasoningLevel.tryParse('unknown'), AiReasoningLevel.balanced);
    });

    test('settings keep a legacy round budget until explicitly configured', () {
      const legacy = AiSettings(
        apiKey: '',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-v4-flash',
        autoGenerate: true,
      );
      expect(legacy.reasoningLevel, AiReasoningLevel.balanced);
      expect(legacy.hasExplicitReasoningLevel, isFalse);
      expect(legacy.effectiveMaxToolRounds, 8);

      final explicit = legacy.copyWith(
        reasoningLevel: AiReasoningLevel.fast,
      );
      expect(explicit.hasExplicitReasoningLevel, isTrue);
      expect(explicit.effectiveMaxToolRounds, 4);
      expect(explicit.effectiveReasoningTimeout, const Duration(seconds: 8));
    });

    test('autonomous policy falls back to safe defaults', () {
      const policy = AiAutonomousPolicy(
        maxTargets: 0,
        maxAmountMinor: 'oops',
        maxPlansPerTurn: -1,
      );
      expect(policy.safeMaxTargets, AiAutonomousPolicy.defaultMaxTargets);
      expect(
        policy.safeMaxPlansPerTurn,
        AiAutonomousPolicy.defaultMaxPlansPerTurn,
      );
      expect(policy.maxAmount, BigInt.from(1000000));
      expect(policy.allowUpdateCategory, isFalse);
      expect(policy.allowUpdateAccount, isFalse);
    });
  });

  group('agent loop budget', () {
    test('stops at the reasoning limit and bounds retries', () {
      final loop = AgentLoop(
        reasoningLevel: AiReasoningLevel.fast,
        maxAutonomousPlans: 2,
      );
      expect(loop.forceFinal, isFalse);
      for (var index = 0; index < 4; index++) {
        expect(loop.tryConsumeToolRound(), isTrue);
      }
      expect(loop.forceFinal, isTrue);
      expect(loop.tryConsumeToolRound(), isFalse);
      expect(loop.remainingToolRounds, 0);

      expect(loop.tryPermissionRetry(), isTrue);
      expect(loop.tryPermissionRetry(), isTrue);
      expect(loop.tryPermissionRetry(), isFalse);
      expect(loop.tryAutonomousPlan(), isTrue);
      expect(loop.tryAutonomousPlan(), isTrue);
      expect(loop.tryAutonomousPlan(), isFalse);
    });
  });

  group('intent and policy', () {
    const classifier = TurnIntentClassifier();

    test('classifies memory save and forget without treating them as writes',
        () {
      final save = classifier.classify(question: '记住以后咖啡都算饮品');
      expect(save.kind, TurnIntentKind.memorySave);
      expect(save.isMemoryWrite, isTrue);
      expect(save.hasWriteIntent, isTrue);

      final forget = classifier.classify(question: '忘掉咖啡的分类偏好');
      expect(forget.kind, TurnIntentKind.memoryForget);
      expect(forget.isMemoryWrite, isTrue);
    });

    test('marks hypotheticals without granting write intent', () {
      final intent = classifier.classify(question: '如果把这笔改成 42 元会怎样');
      expect(intent.kind, TurnIntentKind.read);
      expect(intent.hypothetical, isTrue);
      expect(intent.agentIntent, AiTurnIntent.hypothetical);
      expect(intent.hasWriteIntent, isFalse);
    });

    test('continuation context preserves the original write request', () {
      const history = [
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: '把午餐改成 42 元',
        ),
        TurnIntentHistoryEntry(
          role: TurnIntentRole.assistant,
          content: '找到多个候选。',
          hasAmbiguousCandidates: true,
          toolNames: ['list_transactions'],
        ),
      ];
      final intent = classifier.classify(
        question: '使用 candidate-abc 继续刚才的修改请求',
        history: history,
      );
      final context = intent.continuationContext!;
      expect(context.previousIntent, TurnIntentKind.write);
      expect(context.previousTool, 'list_transactions');
      expect(context.previousQuestion, '把午餐改成 42 元');
      expect(context.candidateReference, 'candidate-abc');
      expect(intent.hasWriteIntent, isTrue);
    });

    test('policy rejects amounts, batches and disabled entity types', () {
      final transactionIntent = classifier.classify(question: '把午餐改成餐饮');
      final categoryIntent = classifier.classify(question: '把午餐分类改成餐饮');
      const limits = AiPolicyLimits(
        maxTargets: 20,
        maxAmountMinor: 100000,
        allowUpdateCategory: false,
      );
      final policy = ActionPolicy(
        autonomous: true,
        policy: limits,
      );

      final tooLarge = policy.decide(
          transactionIntent,
          const _FakePlan(
            typeWireName: 'create_transaction',
            typeName: 'createTransaction',
            targetCount: 1,
            amountMinor: 200000,
          ));
      expect(tooLarge.autoExecute, isFalse);
      expect(tooLarge.reason, contains('金额'));

      final category = policy.decide(
          categoryIntent,
          const _FakePlan(
            typeWireName: 'update_category',
            typeName: 'updateCategory',
            targetCount: 1,
          ));
      expect(category.autoExecute, isFalse);
      expect(category.reason, contains('实体类型'));

      final critical = policy.decide(
          transactionIntent,
          const _FakePlan(
            typeWireName: 'delete_transaction',
            typeName: 'deleteTransaction',
            targetCount: 1,
          ));
      expect(critical.autoExecute, isFalse);
      expect(critical.risk, AiRiskLevel.critical);
    });
  });
}

class _FakePlan implements AiActionPlanLike, AiActionPlanPolicyView {
  const _FakePlan({
    required this.typeWireName,
    required this.typeName,
    required this.targetCount,
    this.amountMinor = 0,
  });

  @override
  final String typeWireName;

  @override
  final String typeName;

  @override
  final int targetCount;

  @override
  final int amountMinor;

  @override
  bool get isDestructive =>
      typeWireName.contains('delete') || typeName.contains('delete');
}
