import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../ai/ai_models.dart';
import '../ai/ai_settings_store.dart';
import '../ai/agent/agent_memory.dart';
import '../ai/agent/agent_policy.dart';
import '../ai/agent/agent_run.dart';
import '../ai/chat_client.dart';
import '../ai/chat/action_executor.dart';
import '../ai/chat/action_plan.dart';
import '../ai/chat/action_plan_store.dart';
import '../ai/chat/chat_controller.dart';
import '../ai/chat/chat_repository.dart';
import '../ai/chat/chat_service.dart';
import '../ai/chat/chat_tool_registry.dart';
import '../ai/insight_period.dart';
import '../ai/insight_repository.dart';
import '../ai/insight_service.dart';
import 'providers.dart';

final aiSettingsStoreProvider = Provider<AiSettingsStore>((ref) {
  return createPlatformAiSettingsStore();
});

final aiSettingsControllerProvider =
    ChangeNotifierProvider<AiSettingsController>((ref) {
  final controller = AiSettingsController(
    store: ref.watch(aiSettingsStoreProvider),
  );
  unawaited(controller.load());
  return controller;
});

final aiChatClientProvider = Provider<AiChatClient>((ref) {
  return OpenAiCompatibleChatClient();
});

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  return ChatRepository(ref.watch(databaseProvider));
});

final aiActionPlanStoreProvider = Provider<AiActionPlanStore>((ref) {
  return AiActionPlanStore(ref.watch(databaseProvider));
});

final aiMemoryStoreProvider = Provider<AiMemoryStore>((ref) {
  return AiMemoryStore(ref.watch(databaseProvider));
});

final aiAgentRunStoreProvider = Provider<AiAgentRunStore>((ref) {
  return AiAgentRunStore(ref.watch(databaseProvider));
});

final aiAuditStoreProvider = Provider<AiAuditStore>((ref) {
  return AiAuditStore(ref.watch(databaseProvider));
});

final aiMemoriesProvider =
    FutureProvider.autoDispose<List<AiMemory>>((ref) async {
  final bookId = ref.watch(selectedBookIdProvider);
  final store = ref.watch(aiMemoryStoreProvider);
  await store.expireDue();
  return store.list(bookId: bookId);
});

final chatToolRegistryProvider = Provider<ChatToolRegistry>((ref) {
  return ChatToolRegistry(
    ledgerRepository: ref.watch(ledgerRepositoryProvider),
    budgetRepository: ref.watch(localBudgetRepositoryProvider),
    recurringRepository: ref.watch(localRecurringRepositoryProvider),
    bookId: ref.watch(selectedBookIdProvider),
    planStore: ref.watch(aiActionPlanStoreProvider),
    merchantRuleStore: ref.watch(merchantRuleStoreProvider),
    attachmentRepository: ref.watch(localAttachmentRepositoryProvider),
    budgetWritesEnabled: ref.watch(apiEndpointProvider) == null,
    memoryStore: ref.watch(aiMemoryStoreProvider),
    memoryMode: ref.watch(
      aiSettingsControllerProvider.select(
        (controller) => controller.settings.memoryMode,
      ),
    ),
  );
});

final chatServiceProvider = Provider<ChatService>((ref) {
  return ChatService(
    chatRepository: ref.watch(chatRepositoryProvider),
    chatClient: ref.watch(aiChatClientProvider),
    toolRegistry: ref.watch(chatToolRegistryProvider),
    memoryStore: ref.watch(aiMemoryStoreProvider),
    runStore: ref.watch(aiAgentRunStoreProvider),
    auditStore: ref.watch(aiAuditStoreProvider),
    latestSettings: () => ref.read(aiSettingsControllerProvider).settings,
    isAppLocked: () => ref.read(appLockControllerProvider).locked,
    currentBookId: () => ref.read(selectedBookIdProvider),
    autoExecutePlan: (plan) async {
      String? blocked() {
        final settings = ref.read(aiSettingsControllerProvider).settings;
        if (!settings.isAutonomous) {
          return '自主模式已关闭，本轮没有写入账本。请在计划卡片中确认。';
        }
        if (ref.read(appLockControllerProvider).locked) {
          return '应用已锁定，本轮没有写入账本。请解锁后在计划卡片确认。';
        }
        if (ref.read(selectedBookIdProvider) != plan.bookId) {
          return '账本已切换，本轮没有写入账本。请在当前账本重新发起。';
        }
        final limits = policyLimitsFromSettings(settings.policy);
        return ActionPolicy(
          autonomous: true,
          policy: limits,
          maxAutonomousTargetCount: settings.policy.safeMaxTargets,
        ).autonomousPermissionRejection(_ProviderPlanView(plan));
      }

      final reason = blocked();
      if (reason != null) throw AiActionException(reason);
      await ref.read(aiActionExecutorProvider).confirm(
            plan.id,
            autonomous: true,
            autonomousGuard: (current) async => blocked(),
          );
      _invalidateAutonomousWrites(ref);
      final latest = await ref.read(aiActionPlanStoreProvider).get(
            plan.id,
            bookId: ref.read(selectedBookIdProvider),
          );
      if (latest == null || latest.status != AiActionPlanStatus.applied) {
        throw const AiActionException(
          '没有确认到计划的完成状态，请查看计划卡片。',
        );
      }
      return latest;
    },
  );
});

final chatControllerProvider = ChangeNotifierProvider<ChatController>((ref) {
  return ChatController(
    chatRepository: ref.watch(chatRepositoryProvider),
    chatService: ref.watch(chatServiceProvider),
    runStore: ref.watch(aiAgentRunStoreProvider),
    bookId: ref.watch(selectedBookIdProvider),
  );
});

final aiActionExecutorProvider = Provider<AiActionExecutor>((ref) {
  return AiActionExecutor(
    database: ref.watch(databaseProvider),
    ledgerRepository: ref.watch(ledgerRepositoryProvider),
    ledgerAppService: ref.watch(ledgerAppServiceProvider),
    planStore: ref.watch(aiActionPlanStoreProvider),
    bookId: ref.watch(selectedBookIdProvider),
    budgetRepository: ref.watch(localBudgetRepositoryProvider),
    recurringRepository: ref.watch(localRecurringRepositoryProvider),
    merchantRuleStore: ref.watch(merchantRuleStoreProvider),
    attachmentRepository: ref.watch(localAttachmentRepositoryProvider),
    auditStore: ref.watch(aiAuditStoreProvider),
    localBudgetWritesEnabled: ref.watch(apiEndpointProvider) == null,
  );
});

final aiActionPlanProvider =
    FutureProvider.family<AiActionPlan?, String>((ref, planId) async {
  final bookId = ref.watch(selectedBookIdProvider);
  final store = ref.watch(aiActionPlanStoreProvider);
  await store.deleteOldPlans(bookId: bookId);
  await store.recoverInterruptedExecutions(bookId: bookId);
  return store.get(planId, bookId: bookId);
});

final insightRepositoryProvider = Provider<InsightRepository>((ref) {
  return InsightRepository(ref.watch(databaseProvider));
});

final insightServiceProvider = Provider<InsightService>((ref) {
  return InsightService(
    ledgerRepository: ref.watch(ledgerRepositoryProvider),
    insightRepository: ref.watch(insightRepositoryProvider),
    chatClient: ref.watch(aiChatClientProvider),
  );
});

final insightSchedulerProvider = Provider<InsightScheduler>((ref) {
  return InsightScheduler(ref.watch(insightServiceProvider));
});

final generatingInsightKeysProvider =
    StateProvider<Set<String>>((ref) => const {});

final aiInsightBootstrapProvider = FutureProvider<void>((ref) async {
  final settings = ref.watch(aiSettingsControllerProvider).settings;
  if (!settings.isConfigured) return;
  await ref
      .read(insightSchedulerProvider)
      .ensureDueInsights(settings: settings);
});

final todayAiInsightProvider = FutureProvider<AiInsightView>((ref) async {
  final settings = ref.watch(aiSettingsControllerProvider).settings;
  if (!settings.isConfigured) {
    return const AiInsightView.unconfigured(kind: InsightKind.daily);
  }
  await ref.watch(aiInsightBootstrapProvider.future);
  return ref
      .read(insightServiceProvider)
      .load(InsightPeriod.daily(DateTime.now()), settings: settings);
});

final monthDailyAiInsightsProvider =
    FutureProvider<Map<String, AiInsightView>>((ref) async {
  ref.watch(aiInsightBootstrapProvider);
  final settings = ref.watch(aiSettingsControllerProvider).settings;
  final month = ref.watch(selectedMonthProvider);
  final transactions = await ref.watch(monthTransactionsProvider.future);
  return ref.read(insightServiceProvider).loadDailyViews(
        month: month,
        transactions: transactions,
        settings: settings,
      );
});

final selectedMonthAiInsightProvider = FutureProvider<AiInsightView>((
  ref,
) async {
  ref.watch(aiInsightBootstrapProvider);
  final settings = ref.watch(aiSettingsControllerProvider).settings;
  final period = InsightPeriod.monthOf(ref.watch(selectedMonthProvider));
  if (!settings.isConfigured) {
    return AiInsightView.unconfigured(kind: period.kind);
  }
  return ref.read(insightServiceProvider).load(period, settings: settings);
});

void _invalidateAutonomousWrites(Ref ref) {
  ref.invalidate(monthTransactionsProvider);
  ref.invalidate(transactionListProvider);
  ref.invalidate(accountBalancesProvider);
  ref.invalidate(categoryReportProvider);
  ref.invalidate(monthlyLedgerSummaryProvider);
  ref.invalidate(exportCsvProvider);
  ref.invalidate(localAttachmentsProvider);
  ref.invalidate(recurringCatchUpProvider);
  ref.invalidate(localMonthBudgetProgressProvider);
  ref.invalidate(localReportTrendProvider);
  ref.invalidate(categoryAccountsProvider('expense'));
  ref.invalidate(categoryAccountsProvider('income'));
  ref.invalidate(reportSummaryProvider);
  ref.invalidate(reportTrendProvider);
  ref.invalidate(reportBudgetProvider);
  ref.invalidate(todayAiInsightProvider);
  ref.invalidate(monthDailyAiInsightsProvider);
  ref.invalidate(selectedMonthAiInsightProvider);
}

bool isInsightGenerating(WidgetRef ref, InsightPeriod period) {
  if (ref.watch(generatingInsightKeysProvider).contains(period.key)) {
    return true;
  }
  final settings = ref.watch(aiSettingsControllerProvider).settings;
  if (!settings.isConfigured || !settings.autoGenerate) return false;
  final bootstrap = ref.watch(aiInsightBootstrapProvider);
  if (!bootstrap.isLoading) return false;
  return InsightPeriod.duePeriods(DateTime.now())
      .any((item) => item.key == period.key);
}

Future<void> regenerateAiInsight(
  WidgetRef ref,
  InsightPeriod period, {
  bool force = true,
}) async {
  final notifier = ref.read(generatingInsightKeysProvider.notifier);
  notifier.update((keys) => {...keys, period.key});
  try {
    final settings = ref.read(aiSettingsControllerProvider).settings;
    await ref
        .read(insightServiceProvider)
        .ensure(period, settings: settings, force: force);
    ref.invalidate(aiInsightBootstrapProvider);
    ref.invalidate(todayAiInsightProvider);
    ref.invalidate(monthDailyAiInsightsProvider);
    ref.invalidate(selectedMonthAiInsightProvider);
  } finally {
    notifier.update((keys) => {...keys}..remove(period.key));
  }
}

class _ProviderPlanView implements AiActionPlanLike, AiActionPlanPolicyView {
  const _ProviderPlanView(this.plan);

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
}
