import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/ai/chat/action_executor.dart';
import 'package:ledgerly_client/ai/chat/action_plan.dart';
import 'package:ledgerly_client/ai/chat/action_plan_store.dart';
import 'package:ledgerly_client/ai/chat/chat_tool_registry.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/data/local_attachment_repository.dart';
import 'package:ledgerly_client/data/local_budget_repository.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase db;
  late LedgerRepository ledger;
  late LedgerAppService app;
  late LocalAttachmentRepository attachments;
  late AiActionPlanStore plans;
  late AiActionExecutor executor;
  late ChatToolRegistry registry;
  var now = DateTime.utc(2026, 12, 13, 10);
  var sequence = 0;

  setUp(() async {
    now = DateTime.utc(2026, 12, 13, 10);
    sequence = 0;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ledger = LedgerRepository(db, deviceIdLoader: () async => 'complete-agent');
    app = LedgerAppService(ledger, budgetRepository: LocalBudgetRepository(db));
    attachments = LocalAttachmentRepository(db);
    plans = AiActionPlanStore(
      db,
      idGenerator: () => 'plan-${++sequence}',
      clock: () => now,
    );
    executor = AiActionExecutor(
      database: db,
      ledgerRepository: ledger,
      ledgerAppService: app,
      planStore: plans,
      bookId: defaultBookId,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      attachmentRepository: attachments,
      clock: () => now,
    );
    registry = ChatToolRegistry(
      ledgerRepository: ledger,
      budgetRepository: LocalBudgetRepository(db),
      recurringRepository: LocalRecurringRepository(db),
      bookId: defaultBookId,
      planStore: plans,
      attachmentRepository: attachments,
      clock: () => now,
    );
    await ledger.seedIfEmpty();
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> createExpense({
    String description = '午餐',
    BigInt? amount,
    String categoryId = '',
  }) async {
    await app.createExpense(
      expenseAccountId:
          categoryId.isEmpty ? accountKeyFood(defaultBookId) : categoryId,
      fundingAccountId: accountKeyCash(defaultBookId),
      amountMinor: amount ?? BigInt.from(3800),
      description: description,
      occurredAt: DateTime(2026, 12, 10, 12).toUtc(),
    );
  }

  Future<Account> accountById(String id) async {
    return (await ledger.listAccounts(defaultBookId, includeArchived: true))
        .firstWhere((account) => account.id == id);
  }

  Future<ChatToolExecution> prepare(
    String tool,
    Map<String, dynamic> arguments,
  ) {
    return registry.execute(
      tool,
      arguments,
      conversationId: 'conversation-1',
      turnId: 'turn-1',
    );
  }

  test('adjustment plans require balanced entries and create one transaction',
      () async {
    final cash = await accountById(accountKeyCash(defaultBookId));
    final food = await accountById(accountKeyFood(defaultBookId));

    await expectLater(
      prepare('prepare_adjustment_transaction_create', {
        'occurredAt': '2026-12-10',
        'entries': [
          {'accountName': cash.name, 'amountYuan': '-10.00'},
          {'accountName': food.name, 'amountYuan': '9.00'},
        ],
      }),
      throwsA(isA<ChatToolException>()),
    );

    final execution = await prepare('prepare_adjustment_transaction_create', {
      'occurredAt': '2026-12-10',
      'description': '期初调整',
      'entries': [
        {'accountName': cash.name, 'amountYuan': '-10.00'},
        {'accountName': food.name, 'amountYuan': '10.00'},
      ],
    });
    final plan = execution.actionPlan!;
    expect(plan.type, AiActionType.createTransaction);
    await executor.confirm(plan.id);

    final summaries = await ledger.watchSummariesSync(defaultBookId);
    expect(summaries, hasLength(1));
    expect(summaries.single.kind, TransactionSummaryKind.adjustment);
    expect(summaries.single.amountMinor, BigInt.from(1000));
  });

  test('deleted transactions can be restored through a plan', () async {
    await createExpense(description: '可恢复午餐');
    final target = (await ledger.watchSummariesSync(defaultBookId)).single;
    final editable = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    await executor.confirm(
      (await plans.createDeletePlan(
        conversationId: 'conversation-1',
        bookId: defaultBookId,
        target: editable!,
      ))
          .id,
    );
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);

    final execution = await prepare('prepare_transaction_restore', {
      'selector': {'keyword': '可恢复午餐', 'allTime': true},
    });
    await executor.confirm(execution.actionPlan!.id);

    final restored = await ledger.watchSummariesSync(defaultBookId);
    expect(restored, hasLength(1));
    expect(restored.single.description, '可恢复午餐');
  });

  test('undo restores a transaction update and is idempotent', () async {
    await createExpense(amount: BigInt.from(3800));
    final target = (await ledger.watchSummariesSync(defaultBookId)).single;
    final editable = await ledger.getEditableTransaction(
      bookId: defaultBookId,
      transactionId: target.id,
    );
    final update = await plans.createUpdatePlan(
      conversationId: 'conversation-1',
      bookId: defaultBookId,
      target: editable!,
      patch: AiTransactionPatch(
        amountMinor: PatchValue<BigInt>.present(BigInt.from(4200)),
      ),
    );
    await executor.confirm(update.id);
    expect(
      (await ledger.getEditableTransaction(
        bookId: defaultBookId,
        transactionId: target.id,
      ))!
          .amountMinor,
      BigInt.from(4200),
    );

    final undo = await executor.undo(update.id);
    expect(undo.status, AiActionPlanStatus.applied);
    expect(
      (await ledger.getEditableTransaction(
        bookId: defaultBookId,
        transactionId: target.id,
      ))!
          .amountMinor,
      BigInt.from(3800),
    );
    final secondUndo = await executor.undo(update.id);
    expect(secondUndo.id, undo.id);
  });

  test('undo removes a locally created transaction exactly once', () async {
    final cash = await accountById(accountKeyCash(defaultBookId));
    final food = await accountById(accountKeyFood(defaultBookId));
    final execution = await prepare('prepare_transaction_create', {
      'occurredAt': '2026-12-10',
      'amountYuan': '45.00',
      'description': '可撤销新建',
      'kind': 'expense',
      'categoryName': food.name,
      'accountName': cash.name,
    });
    await executor.confirm(execution.actionPlan!.id);
    expect(await ledger.watchSummariesSync(defaultBookId), hasLength(1));

    await executor.undo(execution.actionPlan!.id);
    expect(await ledger.watchSummariesSync(defaultBookId), isEmpty);
  });

  test('account archive hides the account and undo brings it back', () async {
    final cash = await accountById(accountKeyCash(defaultBookId));
    final execution = await prepare('prepare_account_archive', {
      'selector': {'accountName': cash.name},
    });
    await executor.confirm(execution.actionPlan!.id);

    expect(
      (await ledger.listAccounts(defaultBookId))
          .any((account) => account.id == cash.id),
      isFalse,
    );
    expect(
      (await ledger.listAccounts(defaultBookId, includeArchived: true))
          .firstWhere((account) => account.id == cash.id)
          .archivedAt,
      isNotNull,
    );

    await executor.undo(execution.actionPlan!.id);
    expect(
      (await ledger.listAccounts(defaultBookId))
          .any((account) => account.id == cash.id),
      isTrue,
    );
  });

  test('category merge moves transactions and hides the source category',
      () async {
    final sourceId = await app.createCategory(
      name: '临时分类',
      type: 'expense',
    );
    await createExpense(description: '合并测试', categoryId: sourceId);
    final target = await accountById(accountKeyTransport(defaultBookId));

    final execution = await prepare('prepare_category_merge', {
      'selector': {'categoryName': '临时分类', 'type': 'expense'},
      'targetCategoryName': target.name,
    });
    await executor.confirm(execution.actionPlan!.id);

    final summary = (await ledger.watchSummariesSync(defaultBookId)).single;
    expect(summary.categoryName, contains(target.name));
    expect(
      (await ledger.listAccounts(defaultBookId))
          .any((account) => account.id == sourceId),
      isFalse,
    );
  });

  test('attachment relink moves metadata to another active transaction',
      () async {
    await createExpense(description: '原交易');
    await createExpense(description: '目标交易', amount: BigInt.from(2800));
    final summaries = await ledger.watchSummariesSync(defaultBookId);
    final source = summaries.firstWhere(
      (transaction) => transaction.description == '原交易',
    );
    final target = summaries.firstWhere(
      (transaction) => transaction.description == '目标交易',
    );
    final attachment = await attachments.insert(
      bookId: defaultBookId,
      transactionId: source.id,
      fileName: 'receipt.pdf',
      mime: 'application/pdf',
      relativePath: 'attachments/receipt.pdf',
    );

    final execution = await prepare('prepare_attachment_relink', {
      'fileName': 'receipt.pdf',
      'selector': {'keyword': '目标交易', 'allTime': true},
    });
    await executor.confirm(execution.actionPlan!.id);

    final relinked = await attachments.get(
      id: attachment.id,
      bookId: defaultBookId,
    );
    expect(relinked!.transactionId, target.id);
  });

  test('budget creation can be undone', () async {
    final budget = await prepare('prepare_budget_create', {
      'name': '总预算',
      'amountYuan': '2000.00',
      'allExpenses': true,
    });
    await executor.confirm(budget.actionPlan!.id);
    final budgets = LocalBudgetRepository(db);
    expect(await budgets.list(defaultBookId), hasLength(1));
    await executor.undo(budget.actionPlan!.id);
    expect(await budgets.list(defaultBookId), isEmpty);
  });

  test('recurring creation can be undone', () async {
    final cash = await accountById(accountKeyCash(defaultBookId));
    final food = await accountById(accountKeyFood(defaultBookId));
    final recurring = await prepare('prepare_recurring_rule_create', {
      'name': '每月午餐',
      'amountYuan': '100.00',
      'kind': 'expense',
      'categoryName': food.name,
      'accountName': cash.name,
      'dayOfMonth': 5,
    });
    await executor.confirm(recurring.actionPlan!.id);
    final recurringRepository = LocalRecurringRepository(db);
    expect(await recurringRepository.list(defaultBookId), hasLength(1));
    await executor.undo(recurring.actionPlan!.id);
    expect(await recurringRepository.list(defaultBookId), isEmpty);
  });
}
