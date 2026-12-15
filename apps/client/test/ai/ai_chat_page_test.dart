import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_memory.dart';
import 'package:ledgerly_client/ai/agent/agent_run.dart';
import 'package:ledgerly_client/ai/agent/reasoning_level.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/ai_settings_store.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_controller.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/application/merchant_rule_store.dart';
import 'package:ledgerly_client/auth/app_lock_store.dart';
import 'package:ledgerly_client/auth/biometric_auth.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_attachment_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';
import 'package:ledgerly_client/l10n/l10n.dart';
import 'package:ledgerly_client/presentation/ai_providers.dart';
import 'package:ledgerly_client/presentation/pages/ai_chat_page.dart';
import 'package:ledgerly_client/presentation/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _configuredSettings = AiSettings(
  apiKey: 'sk-test',
  baseUrl: 'https://api.deepseek.com',
  model: 'deepseek-v4-flash',
  autoGenerate: true,
);

final _testBookProvider = StateProvider<String>((ref) => 'a');

void main() {
  testWidgets('chat page stays usable without a key and offers setup', (
    tester,
  ) async {
    final harness = await _ChatHarness.create(
      settings: AiSettings.unset,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();

    expect(find.textContaining('尚未配置模型'), findsWidgets);
    expect(find.byKey(const Key('ai-chat-input')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat page shows page-aware prompts and privacy copy', (
    tester,
  ) async {
    final harness = await _ChatHarness.create(
      settings: const AiSettings(
        apiKey: 'sk-test',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-v4-flash',
        autoGenerate: true,
      ),
    );
    addTearDown(harness.dispose);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      harness.build(
        AiChatPage(
          launchRequest: ChatLaunchRequest(
            context: ChatPageContext(
              source: ChatEntrySource.reports,
              periodStart: DateTime(2026, 12, 1),
              periodEnd: DateTime(2026, 12, 31),
              periodLabel: '2026年12月',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('继续分析这份报表'), findsWidgets);
    expect(find.text('具体是哪几笔支出'), findsWidgets);
    expect(find.textContaining('不含账本、交易或设备 ID'), findsWidgets);
    expect(find.textContaining('报表上下文'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('autonomous banner can pause auto-apply immediately', (
    tester,
  ) async {
    final harness = await _ChatHarness.create(
      settings: const AiSettings(
        apiKey: 'sk-test',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-v4-flash',
        autoGenerate: true,
        chatExecutionMode: AiChatExecutionMode.autonomous,
      ),
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();
    expect(find.text('完全自主模式已开启'), findsOneWidget);

    await tester.tap(find.text('暂停自动执行'));
    await tester.pumpAndSettle();

    expect(find.text('完全自主模式已开启'), findsNothing);
    expect(
      harness.store.value.chatExecutionMode,
      AiChatExecutionMode.confirm,
    );
  });

  testWidgets(
      'switching from balanced to strict keeps history and draft and sends '
      'strict with 12 rounds and 45 seconds', (tester) async {
    final client = FakeAiChatClient();
    client.completeHandler = (request) async => const AiChatResult(
          text: '{"type":"final","message":"已完成。"}',
        );
    final harness = await _ChatHarness.create(
      settings: _configuredSettings,
      client: client,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();

    expect(find.textContaining('思考：标准'), findsOneWidget);
    expect(find.textContaining('8 轮'), findsWidgets);
    expect(find.textContaining('15 秒'), findsWidgets);

    await tester.enterText(find.byKey(const Key('ai-chat-input')), '历史消息');
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-send')));
    await tester.pumpAndSettle();
    expect(client.requests, hasLength(1));
    expect(client.requests.first.reasoningLevel, AiReasoningLevel.balanced);
    expect(client.requests.first.timeout, const Duration(seconds: 15));
    expect(find.text('历史消息'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('ai-chat-input')),
      '查一下本月支出',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('ai-chat-reasoning-selected-balanced')),
      findsOneWidget,
    );
    expect(find.text('严谨'), findsOneWidget);
    expect(find.textContaining('12 轮'), findsWidgets);
    expect(find.textContaining('45 秒'), findsWidgets);
    expect(find.textContaining('只读预检'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ai-chat-reasoning-strict')));
    await tester.pumpAndSettle();

    expect(
      harness.settingsController.settings.reasoningLevel,
      AiReasoningLevel.strict,
    );
    expect(harness.store.value.reasoningLevel, AiReasoningLevel.strict);
    expect(find.textContaining('思考：严谨'), findsOneWidget);
    expect(find.text('历史消息'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('ai-chat-input')))
          .controller
          ?.text,
      '查一下本月支出',
    );

    await tester.tap(find.byKey(const Key('ai-chat-send')));
    await tester.pumpAndSettle();

    expect(client.requests, hasLength(2));
    final strictRequest = client.requests.last;
    expect(strictRequest.reasoningLevel, AiReasoningLevel.strict);
    expect(strictRequest.timeout, const Duration(seconds: 45));
    expect(strictRequest.systemPrompt, contains('最多可连续执行 12 轮工具'));
    expect(strictRequest.userPrompt, contains('"reasoning_level": "strict"'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reasoning level stays selected after reopening the chat', (
    tester,
  ) async {
    final store = MemoryAiSettingsStore(initial: _configuredSettings);
    final first = await _ChatHarness.create(
      settings: _configuredSettings,
      store: store,
    );
    addTearDown(first.dispose);

    await tester.pumpWidget(first.build(const AiChatPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-strict')));
    await tester.pumpAndSettle();
    expect(
      first.settingsController.settings.reasoningLevel,
      AiReasoningLevel.strict,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final second = await _ChatHarness.create(
      settings: AiSettings.unset,
      store: store,
    );
    addTearDown(second.dispose);
    await tester.pumpWidget(second.build(const AiChatPage()));
    await tester.pumpAndSettle();

    expect(
      second.settingsController.settings.reasoningLevel,
      AiReasoningLevel.strict,
    );
    expect(find.textContaining('思考：严谨'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('ai-chat-reasoning-selected-strict')),
      findsOneWidget,
    );
  });

  testWidgets(
      'failed level save keeps the old level, draft and history, and still '
      'allows sending', (tester) async {
    final client = FakeAiChatClient();
    client.completeHandler = (request) async => const AiChatResult(
          text: '{"type":"final","message":"好的。"}',
        );
    final store = _FlakySettingsStore(initial: _configuredSettings);
    final harness = await _ChatHarness.create(
      settings: _configuredSettings,
      store: store,
      client: client,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('ai-chat-input')), '第一句');
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-send')));
    await tester.pumpAndSettle();
    expect(client.requests, hasLength(1));
    expect(find.text('第一句'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('ai-chat-input')),
      '保留的草稿',
    );
    await tester.pump();
    store.failWrites = true;
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-strict')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      harness.settingsController.settings.reasoningLevel,
      AiReasoningLevel.balanced,
    );
    expect(store.value.reasoningLevel, AiReasoningLevel.balanced);
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('思考：标准'), findsOneWidget);
    expect(find.text('第一句'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('ai-chat-input')))
          .controller
          ?.text,
      '保留的草稿',
    );

    await tester.tap(find.byKey(const Key('ai-chat-send')));
    await tester.pumpAndSettle();

    expect(client.requests, hasLength(2));
    expect(client.requests.last.reasoningLevel, AiReasoningLevel.balanced);
    expect(client.requests.last.timeout, const Duration(seconds: 15));
    expect(find.text('保留的草稿'), findsOneWidget);
  });

  testWidgets('level switching is disabled while a request is running', (
    tester,
  ) async {
    final completer = Completer<AiChatResult>();
    final client = FakeAiChatClient();
    client.completeHandler = (request) => completer.future;
    final harness = await _ChatHarness.create(
      settings: _configuredSettings,
      client: client,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-deep')));
    await tester.pumpAndSettle();
    expect(
      harness.settingsController.settings.reasoningLevel,
      AiReasoningLevel.deep,
    );

    await tester.enterText(find.byKey(const Key('ai-chat-input')), '查预算');
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-send')));
    for (var index = 0; index < 10 && client.requests.isEmpty; index++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(client.requests, hasLength(1));
    expect(harness.chatController.sending, isTrue);

    final menu = tester.widget<PopupMenuButton<AiReasoningLevel>>(
      find.byKey(const Key('ai-chat-reasoning-menu')),
    );
    expect(menu.enabled, isFalse);
    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('ai-chat-reasoning-strict')), findsNothing);

    await harness.settingsController.save(
      harness.settingsController.settings.copyWith(
        reasoningLevel: AiReasoningLevel.strict,
      ),
    );
    await tester.pump();
    expect(find.textContaining('思考：深入'), findsOneWidget);
    expect(client.requests.single.reasoningLevel, AiReasoningLevel.deep);

    completer.complete(
      const AiChatResult(text: '{"type":"final","message":"好了。"}'),
    );
    await tester.pumpAndSettle();
    expect(harness.chatController.sending, isFalse);
    final enabledMenu = tester.widget<PopupMenuButton<AiReasoningLevel>>(
      find.byKey(const Key('ai-chat-reasoning-menu')),
    );
    expect(enabledMenu.enabled, isTrue);
  });

  testWidgets('reasoning menu fits a narrow English layout', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = await _ChatHarness.create(
      settings: _configuredSettings,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      harness.build(const AiChatPage(), locale: const Locale('en')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Reasoning'), findsWidgets);
    expect(find.textContaining('Balanced'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('ai-chat-reasoning-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Strict'), findsOneWidget);
    expect(find.textContaining('12 rounds'), findsWidgets);
    expect(find.textContaining('45s timeout'), findsWidgets);
    expect(find.textContaining('read-only preflight'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('ai-chat-reasoning-strict')));
    await tester.pumpAndSettle();
    expect(find.textContaining('思考'), findsNothing);
    expect(find.textContaining('Reasoning'), findsWidgets);
    expect(find.textContaining('Strict'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat page follows the current controller when the book changes',
      (tester) async {
    final clientA = FakeAiChatClient();
    clientA.completeHandler = (request) async => const AiChatResult(
          text: '{"type":"final","message":"A 回复"}',
        );
    final clientB = FakeAiChatClient();
    clientB.completeHandler = (request) async => const AiChatResult(
          text: '{"type":"final","message":"B 回复"}',
        );
    final harnessA = await _ChatHarness.create(
      settings: _configuredSettings,
      client: clientA,
    );
    addTearDown(harnessA.dispose);
    final harnessB = await _ChatHarness.create(
      settings: _configuredSettings,
      client: clientB,
      bookId: 'book-b',
    );
    addTearDown(harnessB.dispose);

    final conversationA = await harnessA.chats.createConversation(
      bookId: defaultBookId,
      title: 'A 对话',
    );
    await harnessA.chats.appendMessage(
      conversationId: conversationA.id,
      role: ChatMessageRole.user,
      content: '来自 A 的历史',
    );
    final conversationB = await harnessB.chats.createConversation(
      bookId: 'book-b',
      title: 'B 对话',
    );
    await harnessB.chats.appendMessage(
      conversationId: conversationB.id,
      role: ChatMessageRole.user,
      content: '来自 B 的历史',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          chatControllerProvider.overrideWith((ref) {
            final selected = ref.watch(_testBookProvider);
            return selected == 'a'
                ? harnessA.chatController
                : harnessB.chatController;
          }),
          aiSettingsControllerProvider.overrideWith(
            (ref) => harnessA.settingsController,
          ),
          aiSettingsStoreProvider.overrideWithValue(harnessA.store),
        ],
        child: const MaterialApp(home: AiChatPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('来自 A 的历史'), findsOneWidget);
    expect(find.text('来自 B 的历史'), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AiChatPage)),
    );
    container.read(_testBookProvider.notifier).state = 'b';
    await tester.pumpAndSettle();
    expect(find.text('来自 B 的历史'), findsOneWidget);
    expect(find.text('来自 A 的历史'), findsNothing);

    await tester.enterText(find.byKey(const Key('ai-chat-input')), '发给B账本');
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-send')));
    await tester.pumpAndSettle();
    expect(clientB.requests, hasLength(1));
    expect(clientA.requests, isEmpty);
    expect(find.text('B 回复'), findsOneWidget);
  });

  test('reasoning switch keeps tool registry and candidate authorization',
      () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'provider-device',
    );
    await ledger.seedIfEmpty();
    final app = LedgerAppService(ledger);
    for (final description in ['午餐 A', '午餐 B']) {
      await app.createExpense(
        expenseAccountId: accountKeyFood(defaultBookId),
        fundingAccountId: accountKeyCash(defaultBookId),
        amountMinor: BigInt.from(3800),
        description: description,
        occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
      );
    }
    final settingsStore = MemoryAiSettingsStore(initial: _configuredSettings);
    final settingsController = AiSettingsController(store: settingsStore);
    await settingsController.load();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        ledgerRepositoryProvider.overrideWithValue(ledger),
        localBudgetRepositoryProvider.overrideWithValue(
          LocalBudgetRepository(db),
        ),
        localRecurringRepositoryProvider.overrideWithValue(
          LocalRecurringRepository(db),
        ),
        localAttachmentRepositoryProvider.overrideWithValue(
          LocalAttachmentRepository(db),
        ),
        aiActionPlanStoreProvider.overrideWithValue(AiActionPlanStore(db)),
        aiMemoryStoreProvider.overrideWithValue(AiMemoryStore(db)),
        merchantRuleStoreProvider.overrideWithValue(MerchantRuleStore()),
        selectedBookIdProvider.overrideWith(
          (ref) => SelectedBookController(Future.value(<Book>[])),
        ),
        aiSettingsControllerProvider.overrideWith(
          (ref) => settingsController,
        ),
      ],
    );
    addTearDown(container.dispose);

    final registryBefore = container.read(chatToolRegistryProvider);
    final ambiguous = await registryBefore.execute(
      'prepare_transaction_update',
      {
        'selector': {
          'from': '2026-12-10',
          'to': '2026-12-10',
          'keyword': '午餐',
        },
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: 'conversation-t1',
    );
    final candidates = ambiguous.observation.result['candidates'] as List;
    final reference = (candidates.first as Map)['reference'] as String;
    registryBefore.authorizeCandidate(
      reference,
      conversationId: 'conversation-t1',
      tool: 'prepare_transaction_update',
    );

    await settingsController.save(
      settingsController.settings.copyWith(
        reasoningLevel: AiReasoningLevel.strict,
      ),
    );
    final registryAfter = container.read(chatToolRegistryProvider);
    expect(identical(registryBefore, registryAfter), isTrue);

    final selected = await registryAfter.execute(
      'prepare_transaction_update',
      {
        'selector': {'candidateReference': reference},
        'patch': {'amountYuan': '42.00'},
      },
      conversationId: 'conversation-t1',
    );
    expect(selected.actionPlan, isNotNull);
  });

  testWidgets('confirming a plan applies it and continues the waiting run', (
    tester,
  ) async {
    const planPayload = '''
{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}
''';
    final client = FakeAiChatClient();
    client.completeHandler = (_) async {
      if (client.requests.length == 1) {
        return const AiChatResult(text: planPayload);
      }
      return const AiChatResult(
        text: '{"type":"final","message":"已修改 1 笔，剩余预算 355 元。"}',
      );
    };
    final harness = await _ChatHarness.create(
      settings: _configuredSettings,
      client: client,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ai-chat-input')), '记一笔午餐');
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-send')));
    await tester.pumpAndSettle();

    final conversation = harness.chatController.conversation!;
    final plan = (await harness.plans.listForConversation(
      conversation.id,
      bookId: defaultBookId,
    ))
        .single;
    expect(plan.status, AiActionPlanStatus.awaitingConfirmation);
    expect(await harness.ledger.watchSummariesSync(defaultBookId), isEmpty);

    final confirm = find.byKey(Key('ai-action-plan-confirm-${plan.id}'));
    await Scrollable.ensureVisible(
      tester.element(confirm),
      alignment: 0.5,
      duration: Duration.zero,
    );
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(client.requests, hasLength(2));
    expect(
      (await harness.plans.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.applied,
    );
    expect(
        await harness.ledger.watchSummariesSync(defaultBookId), hasLength(1));
    final origin = await harness.plans.originForPlan(
      plan.id,
      bookId: defaultBookId,
    );
    expect(
      (await harness.runs.loadRun(origin!.runId!))!.status,
      AiAgentRunStatus.completed,
    );
    expect(find.text('已修改 1 笔，剩余预算 355 元。'), findsOneWidget);
    expect(find.byKey(const Key('ai-run-continue')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stop button pauses the run and continue resumes the task', (
    tester,
  ) async {
    const queryPayload = '''
{"type":"tool_request","tool":"list_transactions","arguments":{"from":"2026-12-01","to":"2026-12-11","limit":5}}
''';
    final client = FakeAiChatClient();
    final blocked = Completer<AiChatResult>();
    var finish = false;
    client.completeHandler = (_) async {
      if (client.requests.length == 1) {
        return const AiChatResult(text: queryPayload);
      }
      if (finish) {
        return const AiChatResult(
          text: '{"type":"final","message":"继续后完成了查询。"}',
        );
      }
      return blocked.future;
    };
    final harness = await _ChatHarness.create(
      settings: _configuredSettings,
      client: client,
    );
    addTearDown(harness.dispose);

    await tester.pumpWidget(harness.build(const AiChatPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ai-chat-input')), '查本月流水');
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai-chat-send')));
    for (var index = 0; index < 40 && client.requests.length < 2; index++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(client.requests, hasLength(2));
    expect(harness.chatController.sending, isTrue);

    await tester.tap(find.byKey(const Key('ai-chat-stop')));
    for (var index = 0; index < 40 && harness.chatController.sending; index++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(harness.chatController.sending, isFalse);
    expect(harness.chatController.canContinueTask, isTrue);
    expect(find.byKey(const Key('ai-run-continue')), findsOneWidget);

    finish = true;
    await tester.tap(find.byKey(const Key('ai-run-continue')));
    await tester.pumpAndSettle();

    expect(client.requests.length, greaterThanOrEqualTo(3));
    expect(find.text('继续后完成了查询。'), findsOneWidget);
    expect(find.byKey(const Key('ai-run-continue')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _TestSelectedBookController extends SelectedBookController {
  _TestSelectedBookController(String bookId)
      : super(Completer<List<Book>>().future) {
    state = bookId;
  }
}

class _FlakySettingsStore extends MemoryAiSettingsStore {
  _FlakySettingsStore({super.initial});

  bool failWrites = false;

  @override
  Future<void> write(AiSettings settings) async {
    if (failWrites) {
      throw StateError('disk full');
    }
    await super.write(settings);
  }
}

class _ChatHarness {
  _ChatHarness({
    required this.db,
    required this.chats,
    required this.client,
    required this.registry,
    required this.app,
    required this.ledger,
    required this.plans,
    required this.runs,
    required this.executor,
    required this.appLock,
    required this.biometric,
    required this.chatController,
    required this.settingsController,
    required this.store,
  });

  final AppDatabase db;
  final ChatRepository chats;
  final FakeAiChatClient client;
  final ChatToolRegistry registry;
  final LedgerAppService app;
  final LedgerRepository ledger;
  final AiActionPlanStore plans;
  final AiAgentRunStore runs;
  final AiActionExecutor executor;
  final AppLockController appLock;
  final MemoryBiometricAuth biometric;
  final ChatController chatController;
  final AiSettingsController settingsController;
  final MemoryAiSettingsStore store;

  static Future<_ChatHarness> create({
    required AiSettings settings,
    MemoryAiSettingsStore? store,
    FakeAiChatClient? client,
    String bookId = defaultBookId,
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'chat-page-device',
    );
    await ledger.seedIfEmpty();
    final app = LedgerAppService(ledger);
    final chats = ChatRepository(db);
    final plans = AiActionPlanStore(db);
    final runs = AiAgentRunStore(db);
    final budgets = LocalBudgetRepository(db);
    final recurring = LocalRecurringRepository(db);
    final toolRegistry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: budgets,
      recurringRepository: recurring,
      bookId: bookId,
      planStore: plans,
    );
    final chatClient = client ?? FakeAiChatClient();
    final service = ChatService(
      chatRepository: chats,
      chatClient: chatClient,
      toolRegistry: toolRegistry,
      runStore: runs,
    );
    final executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: bookId,
      budgetRepository: budgets,
      recurringRepository: recurring,
    );
    final appLock = AppLockController(store: MemoryAppLockStore());
    await appLock.load();
    final settingsStore = store ?? MemoryAiSettingsStore(initial: settings);
    final settingsController = AiSettingsController(store: settingsStore);
    await settingsController.load();
    final chatController = ChatController(
      chatRepository: chats,
      chatService: service,
      runStore: runs,
      bookId: bookId,
    );
    return _ChatHarness(
      db: db,
      chats: chats,
      client: chatClient,
      registry: toolRegistry,
      app: app,
      ledger: ledger,
      plans: plans,
      runs: runs,
      executor: executor,
      appLock: appLock,
      biometric: MemoryBiometricAuth(),
      chatController: chatController,
      settingsController: settingsController,
      store: settingsStore,
    );
  }

  Widget build(Widget child, {Locale? locale}) {
    final overrides = [
      chatControllerProvider.overrideWith((ref) => chatController),
      aiSettingsControllerProvider.overrideWith(
        (ref) => settingsController,
      ),
      aiSettingsStoreProvider.overrideWithValue(store),
      databaseProvider.overrideWithValue(db),
      ledgerRepositoryProvider.overrideWithValue(ledger),
      localBudgetRepositoryProvider
          .overrideWithValue(LocalBudgetRepository(db)),
      localRecurringRepositoryProvider
          .overrideWithValue(LocalRecurringRepository(db)),
      aiActionPlanStoreProvider.overrideWithValue(plans),
      aiAgentRunStoreProvider.overrideWithValue(runs),
      aiActionExecutorProvider.overrideWithValue(executor),
      appLockControllerProvider.overrideWith((ref) => appLock),
      biometricAuthProvider.overrideWithValue(biometric),
      selectedBookIdProvider.overrideWith(
        (ref) => _TestSelectedBookController(chatController.bookId),
      ),
    ];
    final app = locale == null
        ? MaterialApp(home: child)
        : MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: child,
          );
    return ProviderScope(
      overrides: overrides,
      child: app,
    );
  }

  Future<void> dispose() async {
    await db.close();
  }
}
