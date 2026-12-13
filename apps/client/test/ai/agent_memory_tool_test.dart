import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/agent/agent_memory.dart';
import 'package:ledgerly_client/ai/ai_models.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late AiMemoryStore memories;
  late ChatToolRegistry registry;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'memory-tool');
    memories = AiMemoryStore(
      db,
      idGenerator: () => 'memory-${DateTime.now().microsecondsSinceEpoch}',
    );
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      memoryStore: memories,
      memoryMode: AiMemoryMode.book,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  test('memory tools create and expose candidates without internal ids',
      () async {
    final proposed = await registry.execute(
      'memory_propose',
      {
        'kind': 'categoryPreference',
        'key': 'coffee_category',
        'displayText': '咖啡通常归到饮品',
        'value': {'category_name': '饮品'},
      },
      conversationId: 'conversation-1',
      turnId: 'turn-1',
    );
    expect(proposed.observation.result['status'], 'candidate_created');
    expect(
      proposed.observation.result['requires_confirmation'],
      isTrue,
    );
    expect(proposed.observation.result.toString(), isNot(contains('memory-')));

    final listed = await registry.execute(
      'memory_list',
      const {},
      conversationId: 'conversation-1',
    );
    expect(listed.observation.result['count'], 1);
    expect(
      listed.observation.result.toString(),
      contains('咖啡通常归到饮品'),
    );
    expect(listed.observation.result.toString(), isNot(contains('memory-')));
  });

  test('memory activation is never exposed as a model tool', () async {
    expect(ChatToolRegistry.supportedTools, isNot(contains('memory_activate')));
    await expectLater(
      registry.execute(
        'memory_activate',
        const {},
        conversationId: 'conversation-1',
      ),
      throwsA(isA<ChatToolException>()),
    );
  });

  test('memory mode prevents cross-scope proposals', () async {
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      memoryStore: memories,
      memoryMode: AiMemoryMode.conversation,
    );
    await expectLater(
      registry.execute(
        'memory_propose',
        {
          'kind': 'writingPreference',
          'key': 'language',
          'displayText': '用中文回答',
          'value': {'language': 'zh'},
          'scope': 'user',
        },
        conversationId: 'conversation-1',
      ),
      throwsA(
        isA<ChatToolException>().having(
          (error) => error.message,
          'message',
          contains('范围'),
        ),
      ),
    );
  });
}
