import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/turn_intent.dart';

void main() {
  const classifier = TurnIntentClassifier();
  const policy = ActionPolicy(autonomous: true);

  group('TurnIntentClassifier', () {
    test('classifies an explicit write request', () {
      final intent = classifier.classify(question: '把昨天 38 元午餐改成 42 元');

      expect(intent.kind, TurnIntentKind.write);
      expect(intent.effectiveText, '把昨天 38 元午餐改成 42 元');
      expect(intent.hasWriteIntent, isTrue);
      expect(intent.hasDestructiveIntent, isFalse);
      expect(intent.candidateReference, isNull);
    });

    test('marks budget, category, account, recurring and merchant writes', () {
      const questions = [
        '把本月预算调整到 2000 元',
        '修改午餐分类为交通',
        '更新银行卡账户名称',
        '调整周期规则为每月一次',
        '编辑商户信息',
      ];

      for (final question in questions) {
        final intent = classifier.classify(question: question);
        expect(intent.kind, TurnIntentKind.write, reason: question);
        expect(intent.hasWriteIntent, isTrue, reason: question);
      }
    });

    test('does not treat hypothetical requests as writes', () {
      final intent = classifier.classify(
        question: '如果把午餐改成 42 元会怎样',
      );

      expect(intent.kind, TurnIntentKind.read);
      expect(intent.hasWriteIntent, isFalse);
      expect(intent.hasDestructiveIntent, isFalse);
    });

    test('does not treat negated or analytical requests as writes', () {
      for (final question in const [
        '不要修改午餐分类',
        '别删除这笔交易',
        '别记这笔',
        '怎么修改午餐分类',
        '要不要改账单',
        '把本月外卖里分类错误的改成餐饮，再查预算？',
        '预算和额度有什么区别',
        '帮我看看本月支出',
      ]) {
        final intent = classifier.classify(question: question);
        expect(intent.kind, TurnIntentKind.read, reason: question);
        expect(intent.hasWriteIntent, isFalse, reason: question);
        expect(intent.hasDestructiveIntent, isFalse, reason: question);
      }
    });

    test('classifies previews without granting write intent', () {
      for (final question in const [
        '先生成修改计划，不要执行',
        '先看看这笔交易，不要改',
        '预览一下预算调整',
        '预览',
      ]) {
        final intent = classifier.classify(question: question);
        expect(intent.kind, TurnIntentKind.preview, reason: question);
        expect(intent.hasWriteIntent, isFalse, reason: question);
      }
    });

    test('classifies deletion requests as destructive', () {
      for (final question in const [
        '删除这笔交易',
        '删除预算',
        '删除分类',
        '删除账户',
        '删除附件',
        '删除周期规则',
        '删除这笔',
        '删除',
      ]) {
        final intent = classifier.classify(question: question);
        expect(intent.kind, TurnIntentKind.destructive, reason: question);
        expect(intent.hasWriteIntent, isTrue, reason: question);
        expect(intent.hasDestructiveIntent, isTrue, reason: question);
      }
    });

    test('candidate continuation inherits a write request', () {
      const original = '把午餐 38 元改成 42 元';
      const history = [
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: original,
        ),
        TurnIntentHistoryEntry(
          role: TurnIntentRole.assistant,
          content: '找到多个候选交易，请选择。',
          hasAmbiguousCandidates: true,
        ),
      ];

      final intent = classifier.classify(
        question: '  使用 candidate-abc123 继续刚才的修改请求  ',
        history: history,
      );

      expect(intent.kind, TurnIntentKind.continuation);
      expect(intent.candidateReference, 'candidate-abc123');
      expect(intent.effectiveText, original);
      expect(intent.hasWriteIntent, isTrue);
      expect(intent.hasDestructiveIntent, isFalse);
    });

    test('candidate continuation from a read request stays read-only', () {
      const history = [
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: '看看本月午餐支出',
        ),
      ];

      final intent = classifier.classify(
        question: '使用 candidate-abc123 继续刚才的修改请求',
        history: history,
      );

      expect(intent.kind, TurnIntentKind.continuation);
      expect(intent.effectiveText, '看看本月午餐支出');
      expect(intent.hasWriteIntent, isFalse);
      expect(intent.hasDestructiveIntent, isFalse);
    });

    test('candidate continuation skips earlier confirmations', () {
      const history = [
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: '删除周期规则',
        ),
        TurnIntentHistoryEntry(
          role: TurnIntentRole.assistant,
          content: '计划已生成。',
          hasActionPlanId: true,
        ),
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: '确认',
        ),
      ];

      final intent = classifier.classify(
        question: '使用 candidate-plan-1 继续刚才的修改请求',
        history: history,
      );

      expect(intent.effectiveText, '删除周期规则');
      expect(intent.hasWriteIntent, isTrue);
      expect(intent.hasDestructiveIntent, isTrue);
    });

    test('affirmative reply inherits the previous write intent', () {
      const history = [
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: '调整本月预算到 2000 元',
        ),
      ];

      final intent = classifier.classify(
        question: ' 确认。 ',
        history: history,
      );

      expect(intent.kind, TurnIntentKind.continuation);
      expect(intent.effectiveText, '调整本月预算到 2000 元');
      expect(intent.hasWriteIntent, isTrue);
    });

    test('affirmative reply after a read request has no write intent', () {
      const history = [
        TurnIntentHistoryEntry(
          role: TurnIntentRole.user,
          content: '看看本月预算',
        ),
      ];

      final intent = classifier.classify(
        question: '继续',
        history: history,
      );

      expect(intent.kind, TurnIntentKind.continuation);
      expect(intent.hasWriteIntent, isFalse);
    });
  });

  group('ActionPolicy', () {
    test('allows a matching non-destructive write under the target limit', () {
      final intent = classifier.classify(
        question: '把这些交易都改成餐饮',
      );
      const plan = _FakePlan(
        typeWireName: 'batch_update_transaction',
        typeName: 'batchUpdateTransaction',
        targetCount: 20,
      );

      expect(policy.allowsAutoExecute(intent, plan), isTrue);
    });

    test('rejects a batch above 20 targets', () {
      final intent = classifier.classify(
        question: '把这些交易都改成餐饮',
      );
      const plan = _FakePlan(
        typeWireName: 'batch_update_transaction',
        typeName: 'batchUpdateTransaction',
        targetCount: 21,
      );

      expect(policy.allowsAutoExecute(intent, plan), isFalse);
    });

    test('autonomous off never auto-executes', () {
      final intent = classifier.classify(
        question: '把午餐改成 42 元',
      );
      const plan = _FakePlan();
      const disabledPolicy = ActionPolicy(autonomous: false);

      expect(disabledPolicy.allowsAutoExecute(intent, plan), isFalse);
    });

    test('read and preview intents never auto-execute', () {
      final readIntent = classifier.classify(question: '看看本月交易');
      final previewIntent = classifier.classify(
        question: '先生成修改计划，不要执行',
      );
      const plan = _FakePlan();

      expect(policy.allowsAutoExecute(readIntent, plan), isFalse);
      expect(policy.allowsAutoExecute(previewIntent, plan), isFalse);
    });

    test('destructive intent never auto-executes', () {
      final intent = classifier.classify(question: '删除这笔交易');
      const plan = _FakePlan(
        typeWireName: 'update_transaction',
        typeName: 'updateTransaction',
      );

      expect(policy.allowsAutoExecute(intent, plan), isFalse);
    });

    test('destructive plan never auto-executes', () {
      final intent = classifier.classify(
        question: '把午餐改成 42 元',
      );
      const plan = _FakePlan(
        typeWireName: 'delete_transaction',
        typeName: 'deleteTransaction',
        isDestructive: true,
      );

      expect(policy.allowsAutoExecute(intent, plan), isFalse);
    });

    test('continuation must inherit write intent', () {
      final writeIntent = classifier.classify(
        question: '确认',
        history: const [
          TurnIntentHistoryEntry(
            role: TurnIntentRole.user,
            content: '调整本月预算到 2000 元',
          ),
        ],
      );
      final readIntent = classifier.classify(
        question: '确认',
        history: const [
          TurnIntentHistoryEntry(
            role: TurnIntentRole.user,
            content: '看看本月预算',
          ),
        ],
      );
      const plan = _FakePlan(
        typeWireName: 'update_budget',
        typeName: 'updateBudget',
      );

      expect(policy.allowsAutoExecute(writeIntent, plan), isTrue);
      expect(policy.allowsAutoExecute(readIntent, plan), isFalse);
    });

    test('mixed write and read clauses keep the explicit write scope', () {
      final intent = classifier.classify(
        question: '把本月外卖里分类错误的改成餐饮，再告诉我餐饮预算还剩多少',
      );
      expect(intent.kind, TurnIntentKind.write);
      expect(intent.hasWriteIntent, isTrue);

      const transactionPlan = _FakePlan(
        typeWireName: 'batch_update_transaction',
        typeName: 'batchUpdateTransaction',
        targetCount: 2,
      );
      const budgetPlan = _FakePlan(
        typeWireName: 'update_budget',
        typeName: 'updateBudget',
      );
      const categoryPlan = _FakePlan(
        typeWireName: 'update_category',
        typeName: 'updateCategory',
      );

      expect(policy.allowsAutoExecute(intent, transactionPlan), isTrue);
      expect(policy.allowsAutoExecute(intent, budgetPlan), isFalse);
      expect(policy.allowsAutoExecute(intent, categoryPlan), isFalse);
    });

    test('read-only budget question is not turned into a write', () {
      final intent = classifier.classify(
        question: '再告诉我本月餐饮预算还剩多少',
      );
      expect(intent.kind, TurnIntentKind.read);
      expect(intent.hasWriteIntent, isFalse);
    });

    test('negated, hypothetical and preview mixed requests stay safe', () {
      for (final question in const [
        '不要修改外卖分类，只告诉我预算还剩多少',
        '如果把外卖分类改成餐饮，预算会怎样',
        '先生成修改外卖分类的计划，再查预算',
      ]) {
        final intent = classifier.classify(question: question);
        expect(intent.kind, isNot(TurnIntentKind.write), reason: question);
        expect(intent.hasWriteIntent, isFalse, reason: question);
      }
    });

    test('rejects a plan whose entity does not match the intent text', () {
      final intent = classifier.classify(
        question: '把本月预算改成 2000 元',
      );
      const transactionPlan = _FakePlan(
        typeWireName: 'batch_update_transaction',
        typeName: 'batchUpdateTransaction',
      );
      const budgetPlan = _FakePlan(
        typeWireName: 'update_budget',
        typeName: 'updateBudget',
      );

      expect(policy.allowsAutoExecute(intent, transactionPlan), isFalse);
      expect(policy.allowsAutoExecute(intent, budgetPlan), isTrue);
    });
  });
}

class _FakePlan implements AiActionPlanLike {
  const _FakePlan({
    this.typeWireName = 'update_transaction',
    this.typeName = 'updateTransaction',
    this.targetCount = 1,
    this.isDestructive = false,
  });

  @override
  final String typeWireName;

  @override
  final String typeName;

  @override
  final int targetCount;

  @override
  final bool isDestructive;
}
