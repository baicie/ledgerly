import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/ai_settings_store.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat_client.dart';
import 'package:ledgerly_client/auth/app_lock_store.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';
import 'package:ledgerly_client/presentation/ai_providers.dart';
import 'package:ledgerly_client/presentation/providers.dart';

const _createPayload =
    '{"type":"tool_request","tool":"prepare_transaction_create","arguments":{"occurredAt":"2026-12-10","amountYuan":"38.00","description":"午餐","kind":"expense","categoryName":"餐饮","accountName":"银行卡"}}';

class _FixedBookController extends SelectedBookController {
  _FixedBookController() : super(Completer<List<Book>>().future) {
    state = defaultBookId;
  }
}

void main() {
  test(
      'provider rechecks tightened policy and app lock before autonomous write',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerRepository(
      db,
      deviceIdLoader: () async => 'provider-qa-device',
    );
    await ledger.seedIfEmpty();
    final settings = const AiSettings(
      apiKey: 'sk-test',
      baseUrl: 'https://api.deepseek.com',
      model: 'deepseek-v4-flash',
      autoGenerate: true,
    ).copyWith(chatExecutionMode: AiChatExecutionMode.autonomous);
    final settingsController = AiSettingsController(
      store: MemoryAiSettingsStore(initial: settings),
    );
    await settingsController.load();
    final lock = AppLockController(store: MemoryAppLockStore(pin: '1234'));
    await lock.load();
    await lock.unlock('1234');
    final plans = AiActionPlanStore(db);
    final client = FakeAiChatClient();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        ledgerRepositoryProvider.overrideWithValue(ledger),
        aiActionPlanStoreProvider.overrideWithValue(plans),
        selectedBookIdProvider.overrideWith((ref) => _FixedBookController()),
        aiSettingsControllerProvider.overrideWith((ref) => settingsController),
        appLockControllerProvider.overrideWith((ref) => lock),
        aiChatClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
    final service = container.read(chatServiceProvider);

    client.completeHandler = (_) async {
      await settingsController.save(
        settings.copyWith(
          policy: const AiAutonomousPolicy(allowCreateTransaction: false),
        ),
      );
      return const AiChatResult(text: _createPayload);
    };
    final first = await service.sendMessage(
      bookId: defaultBookId,
      text: '帮我记一笔午餐 38 元，银行卡支付',
      settings: settings,
    );
    expect(
      (await plans.listForConversation(
        first.conversation.id,
        bookId: defaultBookId,
      ))
          .single
          .status,
      AiActionPlanStatus.awaitingConfirmation,
    );
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);

    await settingsController.save(settings);
    client.completeHandler = (_) async {
      lock.lock();
      return const AiChatResult(text: _createPayload);
    };
    final second = await service.sendMessage(
      bookId: defaultBookId,
      text: '帮我记一笔午餐 38 元，银行卡支付',
      settings: settings,
    );
    expect(
      (await plans.listForConversation(
        second.conversation.id,
        bookId: defaultBookId,
      ))
          .single
          .status,
      AiActionPlanStatus.awaitingConfirmation,
    );
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
  });
}
