import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/ai_settings_store.dart';
import 'package:ledgerly_client/ai/chat/chat_controller.dart';
import 'package:ledgerly_client/ai/chat/chat_models.dart';
import 'package:ledgerly_client/ai/chat/chat_repository.dart';
import 'package:ledgerly_client/ai/chat/chat_service.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';
import 'package:ledgerly_client/presentation/ai_providers.dart';
import 'package:ledgerly_client/presentation/pages/ai_chat_page.dart';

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
}

class _ChatHarness {
  _ChatHarness({
    required this.db,
    required this.chatController,
    required this.settingsController,
    required this.store,
  });

  final AppDatabase db;
  final ChatController chatController;
  final AiSettingsController settingsController;
  final MemoryAiSettingsStore store;

  static Future<_ChatHarness> create({required AiSettings settings}) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'chat-page-device',
    );
    await ledger.seedIfEmpty();
    final chats = ChatRepository(db);
    final service = ChatService(
      chatRepository: chats,
      chatClient: FakeAiChatClient(),
      toolRegistry: ChatToolRegistry(
        ledgerRepository: ledger,
        budgetRepository: LocalBudgetRepository(db),
        recurringRepository: LocalRecurringRepository(db),
        bookId: defaultBookId,
      ),
    );
    final store = MemoryAiSettingsStore(initial: settings);
    final settingsController = AiSettingsController(store: store);
    await settingsController.load();
    final chatController = ChatController(
      chatRepository: chats,
      chatService: service,
      bookId: defaultBookId,
    );
    return _ChatHarness(
      db: db,
      chatController: chatController,
      settingsController: settingsController,
      store: store,
    );
  }

  Widget build(Widget child) {
    return ProviderScope(
      overrides: [
        chatControllerProvider.overrideWith((ref) => chatController),
        aiSettingsControllerProvider.overrideWith(
          (ref) => settingsController,
        ),
        aiSettingsStoreProvider.overrideWithValue(store),
      ],
      child: MaterialApp(home: child),
    );
  }

  Future<void> dispose() async {
    await db.close();
  }
}
