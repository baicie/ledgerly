import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/application/merchant_rule_store.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_attachment_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late LocalRecurringRepository recurring;
  late LocalAttachmentRepository attachments;
  late MerchantRuleStore merchantRules;
  late AiActionPlanStore plans;
  late ChatToolRegistry registry;
  late AiActionExecutor executor;
  const conversationId = 'conversation-extended';
  final clock = DateTime(2026, 12, 11, 10);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger =
        LedgerRepository(db, deviceIdLoader: () async => 'extended-device');
    recurring = LocalRecurringRepository(db);
    attachments = LocalAttachmentRepository(
      db,
      byteStore: MemoryAttachmentByteStore(),
    );
    merchantRules = MerchantRuleStore();
    plans = AiActionPlanStore(db, clock: () => clock);
    final budgets = LocalBudgetRepository(db);
    final app = LedgerAppService(ledger, budgetRepository: budgets);
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: budgets,
      recurringRepository: recurring,
      bookId: defaultBookId,
      planStore: plans,
      merchantRuleStore: merchantRules,
      attachmentRepository: attachments,
      clock: () => clock,
    );
    executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: budgets,
      recurringRepository: recurring,
      merchantRuleStore: merchantRules,
      attachmentRepository: attachments,
      clock: () => clock,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<AiActionPlan> prepare(
    String tool,
    Map<String, dynamic> arguments,
  ) async {
    final execution = await registry.execute(
      tool,
      arguments,
      conversationId: conversationId,
    );
    final plan = execution.actionPlan;
    expect(plan, isNotNull);
    return plan!;
  }

  Future<AiActionPlan> confirm(AiActionPlan plan) async {
    await executor.confirm(plan.id);
    final applied = await plans.get(plan.id, bookId: defaultBookId);
    expect(applied, isNotNull);
    expect(applied!.status, AiActionPlanStatus.applied);
    return applied;
  }

  test('recurring rule create, update, and delete execute locally', () async {
    final create = await prepare('prepare_recurring_rule_create', {
      'name': '每月房租',
      'amountYuan': '2500.00',
      'kind': 'expense',
      'categoryName': '房租房贷',
      'accountName': '银行卡',
      'dayOfMonth': 5,
    });
    expect(await recurring.list(defaultBookId), isEmpty);
    await confirm(create);

    var rules = await recurring.list(defaultBookId);
    expect(rules, hasLength(1));
    expect(rules.single.name, '每月房租');
    expect(rules.single.amountMinor, BigInt.from(250000));
    expect(rules.single.dayOfMonth, 5);

    final update = await prepare('prepare_recurring_rule_update', {
      'selector': {'ruleName': '每月房租'},
      'patch': {'deltaYuan': '100.00', 'dayOfMonth': 6},
    });
    await confirm(update);
    rules = await recurring.list(defaultBookId);
    expect(rules.single.amountMinor, BigInt.from(260000));
    expect(rules.single.dayOfMonth, 6);

    final delete = await prepare('prepare_recurring_rule_delete', {
      'selector': {'ruleName': '每月房租'},
    });
    await confirm(delete);
    expect(await recurring.list(defaultBookId), isEmpty);
  });

  test('merchant rule create, update, and delete persist changes', () async {
    final create = await prepare('prepare_merchant_rule_create', {
      'needles': ['咖啡', 'Coffee'],
      'categoryName': '餐饮',
    });
    await confirm(create);

    var rules = await merchantRules.load();
    expect(rules, hasLength(1));
    expect(rules.single.needles, ['咖啡', 'Coffee']);
    expect(rules.single.categoryKey, 'acc_food');

    final update = await prepare('prepare_merchant_rule_update', {
      'selector': {'needle': '咖啡'},
      'patch': {
        'needles': ['咖啡', '拿铁'],
        'categoryName': '日常用餐',
      },
    });
    await confirm(update);
    rules = await merchantRules.load();
    expect(rules.single.needles, ['咖啡', '拿铁']);
    expect(rules.single.categoryKey, 'acc_food_meals');

    final delete = await prepare('prepare_merchant_rule_delete', {
      'selector': {'keyword': '拿铁'},
    });
    await confirm(delete);
    expect(await merchantRules.load(), isEmpty);
  });

  test('attachment delete removes metadata and queued bytes', () async {
    final attachment = await attachments.insert(
      bookId: defaultBookId,
      transactionId: 'tx-1',
      fileName: 'receipt.jpg',
      mime: 'image/jpeg',
      relativePath: 'attachments/receipt.jpg',
    );

    final plan = await prepare('prepare_attachment_delete', {
      'fileName': 'receipt.jpg',
    });
    expect(await attachments.list(bookId: defaultBookId), hasLength(1));
    await confirm(plan);

    expect(await attachments.list(bookId: defaultBookId), isEmpty);
    expect(
        await attachments.get(
          id: attachment.id,
          bookId: defaultBookId,
        ),
        isNull);
  });

  test('account create rejects a concurrent duplicate at execution time',
      () async {
    final plan = await prepare('prepare_account_create', {
      'name': '旅行卡',
      'type': 'asset',
    });
    await ledger.upsertAccount(
      id: accountId(defaultBookId, 'remote-travel'),
      bookId: defaultBookId,
      name: '旅行卡',
      type: 'asset',
    );

    await expectLater(
      executor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    final accounts = await ledger.listAccounts(defaultBookId);
    expect(
      accounts.where((account) => account.name == '旅行卡'),
      hasLength(1),
    );
    expect(
      (await plans.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
  });

  test('account rename rejects a concurrent duplicate at execution time',
      () async {
    final plan = await prepare('prepare_account_update', {
      'selector': {'accountName': '银行卡'},
      'patch': {'name': '旅行卡'},
    });
    await ledger.upsertAccount(
      id: accountId(defaultBookId, 'remote-travel'),
      bookId: defaultBookId,
      name: '旅行卡',
      type: 'asset',
    );

    await expectLater(
      executor.confirm(plan.id),
      throwsA(isA<AiActionException>()),
    );
    final accounts = await ledger.listAccounts(defaultBookId);
    expect(
      accounts.where((account) => account.name == '旅行卡'),
      hasLength(1),
    );
    expect(
      (await plans.get(plan.id, bookId: defaultBookId))!.status,
      AiActionPlanStatus.stale,
    );
  });

  test('complex split transactions can be deleted through a plan', () async {
    const transactionId = 'tx-split';
    final now = DateTime(2026, 12, 10, 12).toUtc();
    await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            id: transactionId,
            bookId: defaultBookId,
            occurredAt: now,
            description: const Value('拆分午餐'),
            version: const Value(1),
            createdAt: now,
          ),
        );
    await db.into(db.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: 'tx-split-0',
            transactionId: transactionId,
            accountId: accountKeyFood(defaultBookId),
            amountMinor: '1000',
            currencyCode: 'CNY',
            entryIndex: 0,
          ),
        );
    await db.into(db.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: 'tx-split-1',
            transactionId: transactionId,
            accountId: accountId(defaultBookId, 'acc_food_meals'),
            amountMinor: '500',
            currencyCode: 'CNY',
            entryIndex: 1,
          ),
        );
    await db.into(db.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: 'tx-split-2',
            transactionId: transactionId,
            accountId: accountKeyCash(defaultBookId),
            amountMinor: '-1500',
            currencyCode: 'CNY',
            entryIndex: 2,
          ),
        );

    final plan = await prepare('prepare_transaction_delete', {
      'selector': {'keyword': '拆分午餐'},
    });
    await confirm(plan);

    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
    final pending = await ledger.listPending(defaultBookId);
    expect(
      pending.where((mutation) => mutation.operation == 'delete'),
      hasLength(1),
    );
  });

  test('complex split transactions allow date and description updates',
      () async {
    const transactionId = 'tx-split-update';
    final now = DateTime(2026, 12, 10, 12).toUtc();
    await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            id: transactionId,
            bookId: defaultBookId,
            occurredAt: now,
            description: const Value('拆分晚餐'),
            version: const Value(1),
            createdAt: now,
          ),
        );
    for (final (index, accountId, amount) in [
      (0, accountKeyFood(defaultBookId), '1200'),
      (1, accountId(defaultBookId, 'acc_food_meals'), '800'),
      (2, accountKeyCash(defaultBookId), '-2000'),
    ]) {
      await db.into(db.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: '$transactionId-$index',
              transactionId: transactionId,
              accountId: accountId,
              amountMinor: amount,
              currencyCode: 'CNY',
              entryIndex: index,
            ),
          );
    }

    final plan = await prepare('prepare_transaction_update', {
      'selector': {'keyword': '拆分晚餐'},
      'patch': {
        'occurredAt': '2026-12-11',
        'description': '拆分晚餐（修正）',
      },
    });
    await confirm(plan);

    final transaction = await (db.select(db.transactions)
          ..where((row) => row.id.equals(transactionId)))
        .getSingle();
    expect(transaction.description, '拆分晚餐（修正）');
    expect(transaction.version, 2);
    final entries = await (db.select(db.transactionEntries)
          ..where((row) => row.transactionId.equals(transactionId))
          ..orderBy([(row) => OrderingTerm.asc(row.entryIndex)]))
        .get();
    expect(
      entries.map((entry) => entry.amountMinor),
      ['1200', '800', '-2000'],
    );
    expect(
      entries.map((entry) => entry.accountId),
      [
        accountKeyFood(defaultBookId),
        accountId(defaultBookId, 'acc_food_meals'),
        accountKeyCash(defaultBookId),
      ],
    );
  });

  test('complex split transactions reject amount edits before planning',
      () async {
    const transactionId = 'tx-split-reject';
    final now = DateTime(2026, 12, 10, 12).toUtc();
    await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            id: transactionId,
            bookId: defaultBookId,
            occurredAt: now,
            description: const Value('拆分退款'),
            version: const Value(1),
            createdAt: now,
          ),
        );
    for (final (index, accountId, amount) in [
      (0, accountKeyFood(defaultBookId), '1000'),
      (1, accountId(defaultBookId, 'acc_food_meals'), '500'),
      (2, accountKeyCash(defaultBookId), '-1500'),
    ]) {
      await db.into(db.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: '$transactionId-$index',
              transactionId: transactionId,
              accountId: accountId,
              amountMinor: amount,
              currencyCode: 'CNY',
              entryIndex: index,
            ),
          );
    }

    await expectLater(
      registry.execute(
        'prepare_transaction_update',
        {
          'selector': {'keyword': '拆分退款'},
          'patch': {'amountYuan': '16.00'},
        },
        conversationId: conversationId,
      ),
      throwsA(isA<ChatToolException>()),
    );
  });

  test('split expense plans write balanced multi-entry transactions', () async {
    final plan = await prepare('prepare_split_expense_create', {
      'occurredAt': '2026-12-10',
      'description': '超市采购',
      'accountName': '银行卡',
      'splits': [
        {'categoryName': '餐饮', 'amountYuan': '30.00'},
        {'categoryName': '日用百货', 'amountYuan': '20.00'},
      ],
    });
    await confirm(plan);

    final transactions = await ledger.watchSummariesSync(defaultBookId);
    expect(transactions, hasLength(1));
    expect(transactions.single.entryCount, 3);
    expect(transactions.single.amountMinor, BigInt.from(5000));
    expect(transactions.single.description, '超市采购');
    final pending = await ledger.listPending(defaultBookId);
    expect(pending, hasLength(1));
    expect(pending.single.operation, 'create');
    expect(pending.single.payloadJson, contains('"source":"ai_agent"'));
  });

  test('refund plans increase the destination balance', () async {
    final before = await ledger.accountBalance(accountKeyCash(defaultBookId));
    final plan = await prepare('prepare_refund_create', {
      'occurredAt': '2026-12-10',
      'amountYuan': '38.00',
      'description': '午餐退款',
      'categoryName': '餐饮',
      'accountName': '现金',
    });
    await confirm(plan);

    final after = await ledger.accountBalance(accountKeyCash(defaultBookId));
    expect(after - before, BigInt.from(3800));
    final transactions = await ledger.watchSummariesSync(defaultBookId);
    expect(transactions, hasLength(1));
    expect(transactions.single.description, '午餐退款');
    expect(transactions.single.entryCount, 2);
  });
}
