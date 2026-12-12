import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../application/auto_backup.dart';
import '../application/attachment_upload_service.dart';
import '../application/backup_auto_password_store.dart';
import '../application/backup_catalog_store.dart';
import '../application/backup_governance_report.dart';
import '../application/backup_health.dart';
import '../application/backup_metadata_store.dart';
import '../application/backup_mirror_store.dart';
import '../application/backup_recovery_drill_audit.dart';
import '../application/backup_restore_audit.dart';
import '../application/backup_schedule.dart';
import '../application/backup_service.dart';
import '../application/feed_search.dart';
import '../application/ledger_app_service.dart';
import '../application/ledger_csv.dart';
import '../application/merchant_rule_store.dart';
import '../application/recurring_scheduler.dart';
import '../application/reports_range.dart';
import '../application/sync_service.dart';
import '../auth/app_lock_store.dart';
import '../auth/auth_repository.dart';
import '../auth/auth_controller.dart';
import '../auth/biometric_auth.dart';
import '../auth/biometric_auth_factory.dart';
import '../auth/platform_session_store.dart';
import '../auth/session_store.dart';
import '../config/api_endpoint.dart';
import '../config/api_endpoint_controller.dart';
import '../data/database.dart';
import '../data/ledger_repository.dart';
import '../data/local_attachment_repository.dart';
import '../data/local_budget_repository.dart';
import '../data/local_recurring_repository.dart';
import '../data/sync_api.dart';
import '../domain/ids.dart';
import '../domain/default_categories.dart';
import '../l10n/l10n.dart';
import '../platform/attachment_store.dart';
import '../platform/attachment_store_factory.dart';
import '../platform/backup_file_port.dart';
import '../platform/user_file_port.dart';
import '../platform/user_file_port_impl.dart';
import '../services/payment_notification_service.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

const _localSessionScope = 'ledgerly-local';

final apiEndpointProvider = Provider<ApiEndpoint?>((ref) => null);

final apiEndpointControllerProvider = Provider<ApiEndpointController>((ref) {
  throw StateError('ApiEndpointController has not been configured.');
});

final sessionStoreProvider = Provider<SessionStore>((ref) {
  final endpoint = ref.watch(apiEndpointProvider);
  return createPlatformSessionStore(endpoint?.baseUrl ?? _localSessionScope);
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final endpoint = ref.watch(apiEndpointProvider);
  if (endpoint == null) {
    throw StateError('Remote authentication is unavailable in local mode.');
  }
  final repository = AuthRepository(
    endpoint: endpoint,
    sessionStore: ref.watch(sessionStoreProvider),
  );
  ref.onDispose(repository.dispose);
  return repository;
});

final authControllerProvider = ChangeNotifierProvider<AuthController>((ref) {
  if (ref.watch(apiEndpointProvider) == null) {
    return AuthController.local();
  }
  final controller = AuthController(ref.watch(authRepositoryProvider));
  unawaited(controller.restore());
  return controller;
});

final ledgerRepositoryProvider = Provider<LedgerRepository>((ref) {
  final sessionStore = ref.watch(sessionStoreProvider);
  return LedgerRepository(
    ref.watch(databaseProvider),
    deviceIdLoader: sessionStore.getOrCreateDeviceId,
  );
});

final booksProvider = FutureProvider<List<Book>>((ref) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  return repo.listBooks();
});

final selectedBookIdProvider =
    StateNotifierProvider<SelectedBookController, String>(
  (ref) => SelectedBookController(ref.watch(booksProvider.future)),
);

final selectedBookProvider = FutureProvider<Book>((ref) async {
  final books = await ref.watch(booksProvider.future);
  final selectedId = ref.watch(selectedBookIdProvider);
  return books.firstWhere(
    (book) => book.id == selectedId,
    orElse: () => books.first,
  );
});

final ledgerAppServiceProvider = Provider<LedgerAppService>((ref) {
  return LedgerAppService(
    ref.watch(ledgerRepositoryProvider),
    bookId: ref.watch(selectedBookIdProvider),
    budgetRepository: ref.watch(localBudgetRepositoryProvider),
  );
});

/// Exposes the persistent merchant rule store so the settings UI can read,
/// add, and remove user-defined classification rules. The store is keyed
/// against SharedPreferences so the rules survive app restarts.
final merchantRuleStoreProvider = Provider<MerchantRuleStore>((ref) {
  return MerchantRuleStore();
});

/// Persistent store backing [reportsRangeProvider].
final reportsRangeStoreProvider = Provider<ReportsRangeStore>((ref) {
  return ReportsRangeStore();
});

/// Currently-selected reports range (month / last 3 months / year / custom).
///
/// The initial value is loaded asynchronously from [reportsRangeStoreProvider].
/// Once persisted, the user's preference survives app restarts.
final reportsRangeProvider =
    StateProvider<ReportsRange>((ref) => ReportsRange.month());

/// Gateway that talks to the platform (Android) notification listener
/// side of the auto-ledger pipeline. Tests override this to swap in a
/// in-memory implementation without going through the MethodChannel.
final paymentNotificationGatewayProvider =
    Provider<PaymentNotificationGateway>((ref) {
  return PaymentNotificationService();
});

class SelectedBookController extends StateNotifier<String> {
  SelectedBookController(this._booksFuture) : super(defaultBookId) {
    _restore();
  }

  final Future<List<Book>> _booksFuture;
  static const _preferenceKey = 'selected_book_id';

  Future<void> _restore() async {
    final books = await _booksFuture;
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getString(_preferenceKey);
    if (books.any((book) => book.id == saved)) {
      state = saved!;
    } else if (books.isNotEmpty && !books.any((book) => book.id == state)) {
      state = books.first.id;
    }
  }

  Future<void> select(String bookId) async {
    state = bookId;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_preferenceKey, bookId);
  }
}

final appLockStoreProvider = Provider<AppLockStore>((ref) {
  return createPlatformAppLockStore();
});

final biometricAuthProvider = Provider<BiometricAuth>((ref) {
  return createPlatformBiometricAuth();
});

final appLockControllerProvider =
    ChangeNotifierProvider<AppLockController>((ref) {
  final controller = AppLockController(
    store: ref.watch(appLockStoreProvider),
    biometric: ref.watch(biometricAuthProvider),
  );
  unawaited(controller.load());
  return controller;
});

final userFilePortProvider = Provider<UserFilePort>((ref) {
  return createPlatformUserFilePort();
});

/// Platform port for backup file I/O. Tests override this provider to
/// inject [InMemoryBackupFilePort] so widgets can be exercised without
/// touching the real filesystem.
final backupFilePortProvider = Provider<BackupFilePort>((ref) {
  return createPlatformBackupFilePort();
});

/// SharedPreferences-backed store for backup metadata (last backup
/// timestamp + path). Surfaced as a provider so the data governance
/// page can react to fresh exports without rebuilding the service.
final backupMetadataStoreProvider = Provider<BackupMetadataStore>((ref) {
  return BackupMetadataStore();
});

/// Reactive view of the persisted backup metadata. Pages invalidate
/// this provider after a successful export / wipe so the UI re-reads
/// the store and rebuilds the status card / stale banner.
final backupMetadataProvider = FutureProvider<BackupMetadata>((ref) async {
  final store = ref.watch(backupMetadataStoreProvider);
  return store.read();
});

final backupCatalogStoreProvider = Provider<BackupCatalogStore>((ref) {
  return BackupCatalogStore();
});

final backupCatalogProvider = FutureProvider<List<BackupArtifact>>((ref) async {
  return ref.watch(backupCatalogStoreProvider).read();
});

/// Ephemeral export password. The data-governance page writes the
/// value as the user types and clears it after a successful export so
/// it never lives past the current backup action.
final encryptedBackupPasswordProvider = StateProvider<String?>((ref) => null);

final backupServiceProvider = Provider<BackupService>((ref) {
  final session = ref.watch(sessionStoreProvider);
  return BackupService(
    database: ref.watch(databaseProvider),
    recurring: ref.watch(localRecurringRepositoryProvider),
    budgets: ref.watch(localBudgetRepositoryProvider),
    attachments: ref.watch(localAttachmentRepositoryProvider),
    merchantRules: ref.watch(merchantRuleStoreProvider),
    filePort: ref.watch(backupFilePortProvider),
    deviceIdLoader: session.getOrCreateDeviceId,
    metadata: ref.watch(backupMetadataStoreProvider),
    catalog: ref.watch(backupCatalogStoreProvider),
    audits: ref.watch(backupRestoreAuditStoreProvider),
    mirror: ref.watch(backupMirrorStoreProvider),
    drillAudits: ref.watch(backupRecoveryDrillAuditStoreProvider),
  );
});

final backupRecoveryDrillAuditStoreProvider =
    Provider<BackupRecoveryDrillAuditStore>((ref) {
  return BackupRecoveryDrillAuditStore();
});

final backupRestoreAuditStoreProvider =
    Provider<BackupRestoreAuditStore>((ref) {
  return BackupRestoreAuditStore();
});

final backupMirrorStoreProvider = Provider<BackupMirrorStore>((ref) {
  return BackupMirrorStore();
});

final backupMirrorDirectoryProvider = FutureProvider<String?>((ref) {
  return ref.watch(backupMirrorStoreProvider).read();
});

final backupRestoreAuditsProvider =
    FutureProvider<List<BackupRestoreAudit>>((ref) async {
  return ref.watch(backupRestoreAuditStoreProvider).read();
});

final backupHealthServiceProvider = Provider<BackupHealthService>((ref) {
  return BackupHealthService(
    metadata: ref.watch(backupMetadataStoreProvider),
    schedule: ref.watch(backupScheduleStoreProvider),
    catalog: ref.watch(backupCatalogStoreProvider),
    passwords: ref.watch(backupAutoPasswordStoreProvider),
    audits: ref.watch(backupRestoreAuditStoreProvider),
    mirror: ref.watch(backupMirrorStoreProvider),
    filePort: ref.watch(backupFilePortProvider),
    backups: ref.watch(backupServiceProvider),
    drillAudits: ref.watch(backupRecoveryDrillAuditStoreProvider),
  );
});

final backupHealthProvider = FutureProvider<BackupHealthSnapshot>((ref) {
  return ref.watch(backupHealthServiceProvider).check();
});

final backupGovernanceReportServiceProvider =
    Provider<BackupGovernanceReportService>((ref) {
  return BackupGovernanceReportService(
    health: ref.watch(backupHealthServiceProvider),
    catalog: ref.watch(backupCatalogStoreProvider),
    audits: ref.watch(backupRestoreAuditStoreProvider),
    recoveryDrills: ref.watch(backupRecoveryDrillAuditStoreProvider),
  );
});

final backupScheduleStoreProvider = Provider<BackupScheduleStore>((ref) {
  return BackupScheduleStore();
});

final backupAutoPasswordStoreProvider = Provider<BackupAutoPasswordStore>(
  (ref) => PlatformBackupAutoPasswordStore(),
);

final backupScheduleProvider = FutureProvider<BackupSchedule>((ref) async {
  return ref.watch(backupScheduleStoreProvider).read();
});

final autoBackupCoordinatorProvider = Provider<AutoBackupCoordinator>((ref) {
  return AutoBackupCoordinator(
    schedule: ref.watch(backupScheduleStoreProvider),
    metadata: ref.watch(backupMetadataStoreProvider),
    backups: ref.watch(backupServiceProvider),
    passwords: ref.watch(backupAutoPasswordStoreProvider),
  );
});

/// Opportunistic backup check on launch / resume. Failures stay on
/// [AutoBackupTickResult.error] so a disk hiccup cannot take down the
/// rest of [LedgerlyApp].
final autoBackupTickProvider =
    FutureProvider<AutoBackupTickResult>((ref) async {
  await ref.watch(ledgerRepositoryProvider).seedIfEmpty();
  return ref.read(autoBackupCoordinatorProvider).tick();
});

final attachmentStoreProvider = Provider<AttachmentStore>((ref) {
  return createPlatformAttachmentStore();
});

/// Platform-backed byte store for attachment binaries. Surfaces in
/// [LocalAttachmentRepository] so the backup flow can bundle the
/// raw bytes (Phase 9). Injected separately from the database so
/// tests can swap in an in-memory implementation without touching
/// the filesystem.
final attachmentByteStoreProvider = Provider<AttachmentByteStore>((ref) {
  return createPlatformAttachmentByteStore();
});

final localBudgetRepositoryProvider = Provider<LocalBudgetRepository>((ref) {
  return LocalBudgetRepository(ref.watch(databaseProvider));
});

final localRecurringRepositoryProvider =
    Provider<LocalRecurringRepository>((ref) {
  return LocalRecurringRepository(ref.watch(databaseProvider));
});

final localAttachmentRepositoryProvider =
    Provider<LocalAttachmentRepository>((ref) {
  return LocalAttachmentRepository(
    ref.watch(databaseProvider),
    byteStore: ref.watch(attachmentByteStoreProvider),
  );
});

final attachmentUploadServiceProvider =
    Provider<AttachmentUploadService>((ref) {
  return AttachmentUploadService(
    repository: ref.watch(localAttachmentRepositoryProvider),
    api: ref.watch(syncApiProvider),
    auth: ref.watch(authRepositoryProvider),
    ledger: ref.watch(ledgerRepositoryProvider),
  );
});

final canUploadAttachmentsProvider = Provider<bool>((ref) {
  if (ref.watch(isLocalModeProvider)) return false;
  return ref.watch(authControllerProvider).state.status ==
      AuthStatus.authenticated;
});

final attachmentCloudSyncProvider =
    FutureProvider.autoDispose<AttachmentCloudSyncResult?>((ref) async {
  if (!ref.watch(canUploadAttachmentsProvider)) return null;
  final localBookId = ref.watch(selectedBookIdProvider);
  final result = await ref
      .read(attachmentUploadServiceProvider)
      .syncRemote(localBookId: localBookId);
  ref.invalidate(localAttachmentsProvider);
  return result;
});

final attachmentRetryProvider =
    FutureProvider.autoDispose<AttachmentRetryReport?>((ref) async {
  if (!ref.watch(canUploadAttachmentsProvider)) return null;
  final localBookId = ref.watch(selectedBookIdProvider);
  final report = await ref
      .read(attachmentUploadServiceProvider)
      .retryFailedUploads(localBookId: localBookId);
  if (report.attempted > 0) {
    ref.invalidate(localAttachmentsProvider);
  }
  return report;
});

final recurringSchedulerProvider = Provider<RecurringScheduler>((ref) {
  return RecurringScheduler(
    rules: ref.watch(localRecurringRepositoryProvider),
    ledger: ref.watch(ledgerAppServiceProvider),
    repository: ref.watch(ledgerRepositoryProvider),
  );
});

final recurringCatchUpProvider = FutureProvider<int>((ref) async {
  await ref.watch(ledgerRepositoryProvider).seedIfEmpty();
  return ref.read(recurringSchedulerProvider).catchUp();
});

final localAttachmentsProvider =
    FutureProvider<List<LocalAttachmentRecord>>((ref) async {
  await ref.watch(ledgerRepositoryProvider).seedIfEmpty();
  await ref.watch(transactionListProvider.future);
  return ref
      .read(localAttachmentRepositoryProvider)
      .list(bookId: ref.watch(selectedBookIdProvider));
});

final syncApiProvider = Provider<SyncApi>((ref) {
  return SyncApi(
    dio: ref.watch(authRepositoryProvider).authenticatedClient,
  );
});

final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(
    ref.watch(ledgerRepositoryProvider),
    ref.watch(syncApiProvider),
    ref.watch(authRepositoryProvider),
  );
});

final selectedMonthProvider = StateProvider<DateTime>((ref) {
  final now = DateTime.now();
  return DateTime(now.year, now.month);
});

({DateTime start, DateTime end}) monthUtcRange(DateTime month) {
  return (
    start: DateTime(month.year, month.month).toUtc(),
    end: DateTime(month.year, month.month + 1).toUtc(),
  );
}

final transactionListProvider =
    StreamProvider<List<TransactionSummary>>((ref) async* {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  yield* repo.watchSummaries(ref.watch(selectedBookIdProvider));
});

final monthTransactionsProvider =
    FutureProvider<List<TransactionSummary>>((ref) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  await ref.watch(transactionListProvider.future);
  final month = ref.watch(selectedMonthProvider);
  final range = monthUtcRange(month);
  return repo.watchSummariesSync(
    ref.watch(selectedBookIdProvider),
    monthStart: range.start,
    monthEnd: range.end,
  );
});

class AccountBalanceRow {
  AccountBalanceRow({
    required this.id,
    required this.name,
    required this.type,
    required this.balance,
    this.parentAccountId,
  });
  final String id;
  final String name;
  final String type;
  final BigInt balance;
  final String? parentAccountId;
}

class CategoryAccountRow {
  const CategoryAccountRow({
    required this.id,
    required this.name,
    required this.type,
    this.parentAccountId,
  });

  final String id;
  final String name;
  final String type;
  final String? parentAccountId;
}

final categoryAccountsProvider =
    FutureProvider.family<List<CategoryAccountRow>, String>((ref, type) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  final accounts =
      await repo.listCategories(ref.watch(selectedBookIdProvider), type);
  final rows = accounts
      .map(
        (account) => CategoryAccountRow(
          id: account.id,
          name: account.name,
          type: account.type,
          parentAccountId: account.parentAccountId,
        ),
      )
      .toList();
  final byId = {for (final row in rows) row.id: row};
  rows.sort((left, right) {
    final leftRoot = byId[left.parentAccountId] ?? left;
    final rightRoot = byId[right.parentAccountId] ?? right;
    final rootOrder = defaultCategorySortOrder(leftRoot.name)
        .compareTo(defaultCategorySortOrder(rightRoot.name));
    if (rootOrder != 0) return rootOrder;
    if (left.parentAccountId == null && right.parentAccountId != null) {
      return -1;
    }
    if (left.parentAccountId != null && right.parentAccountId == null) return 1;
    final categoryOrder = defaultCategorySortOrder(left.name)
        .compareTo(defaultCategorySortOrder(right.name));
    if (categoryOrder != 0) return categoryOrder;
    return left.name.compareTo(right.name);
  });
  return rows;
});

final accountBalancesProvider =
    FutureProvider<List<AccountBalanceRow>>((ref) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  await ref.watch(transactionListProvider.future);
  final accounts = await repo.listAccounts(ref.watch(selectedBookIdProvider));
  final rows = <AccountBalanceRow>[];
  for (final a in accounts) {
    rows.add(
      AccountBalanceRow(
        id: a.id,
        name: a.name,
        type: a.type,
        balance: await repo.accountBalance(a.id),
        parentAccountId: a.parentAccountId,
      ),
    );
  }
  return rows;
});

class CategoryAmount {
  CategoryAmount({
    required this.name,
    required this.amount,
    required this.transactionCount,
  });

  final String name;
  final BigInt amount;
  final int transactionCount;
}

final categoryReportProvider =
    FutureProvider<List<CategoryAmount>>((ref) async {
  final transactions = await ref.watch(monthTransactionsProvider.future);
  final amounts = <String, BigInt>{};
  final counts = <String, int>{};
  for (final transaction in transactions) {
    if (transaction.kind != TransactionSummaryKind.expense) continue;
    final category = transaction.categoryName ?? 'Other';
    amounts.update(
      category,
      (amount) => amount + transaction.amountMinor,
      ifAbsent: () => transaction.amountMinor,
    );
    counts.update(category, (count) => count + 1, ifAbsent: () => 1);
  }
  final rows = amounts.entries
      .map(
        (entry) => CategoryAmount(
          name: entry.key,
          amount: entry.value,
          transactionCount: counts[entry.key] ?? 0,
        ),
      )
      .toList();
  rows.sort((a, b) => b.amount.compareTo(a.amount));
  return rows;
});

class MonthlyLedgerSummary {
  MonthlyLedgerSummary({
    required this.incomeMinor,
    required this.expenseMinor,
    required this.transactionCount,
  });

  final BigInt incomeMinor;
  final BigInt expenseMinor;
  final int transactionCount;
  BigInt get balanceMinor => incomeMinor - expenseMinor;
}

final monthlyLedgerSummaryProvider =
    FutureProvider<MonthlyLedgerSummary>((ref) async {
  final transactions = await ref.watch(monthTransactionsProvider.future);
  return summarizeMonth(transactions);
});

/// Computes a monthly summary restricted to transactions whose `source` tag
/// matches [filter] (or all transactions when [filter] is `FeedSourceFilter.all`).
final filteredMonthlyLedgerSummaryProvider = FutureProvider.family
    .autoDispose<MonthlyLedgerSummary, FeedSourceFilter>((ref, filter) async {
  final transactions = await ref.watch(monthTransactionsProvider.future);
  if (filter == FeedSourceFilter.all) {
    return summarizeMonth(transactions);
  }
  final filtered = transactions
      .where((transaction) => matchesFeedSource(transaction, filter))
      .toList();
  return summarizeMonth(filtered);
});

MonthlyLedgerSummary summarizeMonth(List<TransactionSummary> transactions) {
  var income = BigInt.zero;
  var expense = BigInt.zero;
  for (final transaction in transactions) {
    switch (transaction.kind) {
      case TransactionSummaryKind.income:
        income += transaction.amountMinor;
      case TransactionSummaryKind.expense:
        expense += transaction.amountMinor;
      case TransactionSummaryKind.transfer:
      case TransactionSummaryKind.adjustment:
        break;
    }
  }
  return MonthlyLedgerSummary(
    incomeMinor: income,
    expenseMinor: expense,
    transactionCount: transactions.length,
  );
}

class SyncStatusView {
  const SyncStatusView({
    required this.label,
    required this.cursor,
    required this.pendingCount,
    this.lastError,
    this.remoteBookId,
  });
  final String label;
  final int cursor;
  final int pendingCount;
  final String? lastError;
  final String? remoteBookId;
}

final syncStatusProvider = FutureProvider<SyncStatusView>((ref) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  final state = await repo.syncState(ref.watch(selectedBookIdProvider));
  final pending = await repo.listPending(ref.watch(selectedBookIdProvider));
  return SyncStatusView(
    label: state?.lastError == null
        ? L10n.current.syncReady
        : L10n.current.syncError,
    cursor: state?.cursor ?? 0,
    pendingCount: pending.length,
    lastError: state?.lastError,
    remoteBookId: state?.remoteBookId,
  );
});

final conflictsProvider = FutureProvider<List<SyncConflictItem>>((ref) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  final rows = await repo.listConflicts(ref.watch(selectedBookIdProvider));
  return rows
      .map(
        (c) => SyncConflictItem(
          id: c.id,
          entityId: c.entityId,
          reason: c.reason,
          remoteVersion: c.remoteVersion,
        ),
      )
      .toList();
});

class SyncConflictItem {
  SyncConflictItem({
    required this.id,
    required this.entityId,
    required this.reason,
    required this.remoteVersion,
  });
  final String id;
  final String entityId;
  final String reason;
  final int? remoteVersion;
}

final exportCsvProvider = FutureProvider<String>((ref) async {
  final repo = ref.watch(ledgerRepositoryProvider);
  await repo.seedIfEmpty();
  final txs = await repo.watchSummariesSync(ref.watch(selectedBookIdProvider));
  return buildLedgerCsv(txs, l10n: L10n.current);
});

class LocalBudgetProgress {
  const LocalBudgetProgress({required this.budget, required this.spent});

  final LocalBudgetRecord budget;
  final BigInt spent;

  BigInt get remaining => budget.amountMinor - spent;
}

final localMonthBudgetProgressProvider =
    FutureProvider<List<LocalBudgetProgress>>((ref) async {
  await ref.watch(ledgerRepositoryProvider).seedIfEmpty();
  final records = await ref
      .watch(localBudgetRepositoryProvider)
      .list(ref.watch(selectedBookIdProvider));
  final transactions = await ref.watch(monthTransactionsProvider.future);
  final categories =
      await ref.watch(categoryAccountsProvider('expense').future);
  final parentById = {
    for (final category in categories) category.id: category.parentAccountId,
  };
  return [
    for (final record in records)
      LocalBudgetProgress(
        budget: record,
        spent: spentForBudget(
          budget: record,
          transactions: transactions,
          parentById: parentById,
        ),
      ),
  ];
});

/// Computes income/expense for the last [monthCount] months using local
/// ledger data. Returns one [ReportTrendPoint] per month, oldest first.
final localReportTrendProvider =
    FutureProvider<List<ReportTrendPoint>>((ref) async {
  await ref.watch(ledgerRepositoryProvider).seedIfEmpty();
  final bookId = ref.watch(selectedBookIdProvider);
  final repo = ref.watch(ledgerRepositoryProvider);
  final range = ref.watch(reportsRangeProvider);
  final monthCount = range.monthCount;
  final anchor = range.anchor;
  final points = <ReportTrendPoint>[];

  for (var i = monthCount - 1; i >= 0; i--) {
    final month = DateTime(anchor.year, anchor.month - i);
    final bounds = monthUtcRange(month);
    final transactions = await repo.watchSummariesSync(
      bookId,
      monthStart: bounds.start,
      monthEnd: bounds.end,
    );
    var income = BigInt.zero;
    var expense = BigInt.zero;
    for (final t in transactions) {
      switch (t.kind) {
        case TransactionSummaryKind.income:
          income += t.amountMinor;
        case TransactionSummaryKind.expense:
          expense += t.amountMinor;
        case TransactionSummaryKind.transfer:
        case TransactionSummaryKind.adjustment:
          break;
      }
    }
    points.add(ReportTrendPoint(
      month:
          '${month.year.toString().padLeft(4, '0')}-${month.month.toString().padLeft(2, '0')}',
      incomeMinor: income,
      expenseMinor: expense,
      netMinor: income - expense,
    ));
  }

  return points;
});

void invalidateLedgerViews(WidgetRef ref) {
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
}

String formatMinor(BigInt minor) {
  final negative = minor.isNegative;
  final abs = minor.abs();
  final yuan = abs ~/ BigInt.from(100);
  final cents = abs % BigInt.from(100);
  return '${negative ? '-' : ''}$yuan.${cents.toString().padLeft(2, '0')}';
}

// ---------------------------------------------------------------------------
// Server-side reporting (analytics dashboard)
// ---------------------------------------------------------------------------

class ReportSummary {
  ReportSummary({
    required this.incomeMinor,
    required this.expenseMinor,
    required this.netMinor,
    required this.baseCurrency,
    required this.categories,
    required this.plan,
  });

  factory ReportSummary.fromJson(Map<String, dynamic> json) {
    final categories = (json['categories'] as List? ?? const [])
        .map(
            (e) => ReportCategory.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    return ReportSummary(
      incomeMinor: BigInt.parse(json['incomeMinor']?.toString() ?? '0'),
      expenseMinor: BigInt.parse(json['expenseMinor']?.toString() ?? '0'),
      netMinor: BigInt.parse(json['netMinor']?.toString() ?? '0'),
      baseCurrency: json['baseCurrency']?.toString() ?? 'CNY',
      categories: categories,
      plan: json['plan']?.toString(),
    );
  }

  final BigInt incomeMinor;
  final BigInt expenseMinor;
  final BigInt netMinor;
  final String baseCurrency;
  final List<ReportCategory> categories;
  final String? plan;
}

class ReportCategory {
  ReportCategory({
    required this.name,
    required this.amountMinor,
    required this.currency,
  });

  factory ReportCategory.fromJson(Map<String, dynamic> json) {
    return ReportCategory(
      name: json['name']?.toString() ?? 'Other',
      amountMinor: BigInt.parse(json['amountMinor']?.toString() ?? '0'),
      currency: json['currency']?.toString() ?? 'CNY',
    );
  }

  final String name;
  final BigInt amountMinor;
  final String currency;
}

class ReportTrendPoint {
  ReportTrendPoint({
    required this.month,
    required this.incomeMinor,
    required this.expenseMinor,
    required this.netMinor,
  });

  factory ReportTrendPoint.fromJson(Map<String, dynamic> json) {
    return ReportTrendPoint(
      month: json['month']?.toString() ?? '',
      incomeMinor: BigInt.parse(json['incomeMinor']?.toString() ?? '0'),
      expenseMinor: BigInt.parse(json['expenseMinor']?.toString() ?? '0'),
      netMinor: BigInt.parse(json['netMinor']?.toString() ?? '0'),
    );
  }

  final String month;
  final BigInt incomeMinor;
  final BigInt expenseMinor;
  final BigInt netMinor;
}

class ReportBudgetItem {
  ReportBudgetItem({
    required this.id,
    required this.name,
    required this.budgetMinor,
    required this.actualMinor,
    required this.currency,
    required this.status,
  });

  factory ReportBudgetItem.fromJson(Map<String, dynamic> json) {
    return ReportBudgetItem(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Budget',
      budgetMinor: BigInt.parse(json['budgetMinor']?.toString() ?? '0'),
      actualMinor: BigInt.parse(json['actualMinor']?.toString() ?? '0'),
      currency: json['currency']?.toString() ?? 'CNY',
      status: json['status']?.toString() ?? 'ok',
    );
  }

  final String id;
  final String name;
  final BigInt budgetMinor;
  final BigInt actualMinor;
  final String currency;
  final String status;

  double get ratio {
    if (budgetMinor <= BigInt.zero) return 0;
    return double.parse(actualMinor.toString()) /
        double.parse(budgetMinor.toString());
  }
}

/// True when the app is running in local-only mode (no remote API).
final isLocalModeProvider = Provider<bool>((ref) {
  return ref.watch(apiEndpointProvider) == null;
});

final reportSummaryProvider = FutureProvider<ReportSummary>((ref) async {
  final range = ref.watch(reportsRangeProvider);
  if (ref.watch(isLocalModeProvider)) {
    return _reportSummaryLocal(ref, range);
  }
  final api = ref.watch(syncApiProvider);
  final bookId = ref.watch(selectedBookIdProvider);
  final bounds = range.resolve();
  final from = bounds.start.toUtc();
  final to = bounds.end.toUtc();
  final fromIso =
      '${from.year.toString().padLeft(4, '0')}-${from.month.toString().padLeft(2, '0')}-${from.day.toString().padLeft(2, '0')}T${from.hour.toString().padLeft(2, '0')}:${from.minute.toString().padLeft(2, '0')}:00Z';
  final toIso =
      '${to.year.toString().padLeft(4, '0')}-${to.month.toString().padLeft(2, '0')}-${to.day.toString().padLeft(2, '0')}T${to.hour.toString().padLeft(2, '0')}:${to.minute.toString().padLeft(2, '0')}:00Z';
  final json = await api.reportSummary(
    bookId: bookId,
    from: fromIso,
    to: toIso,
  );
  return ReportSummary.fromJson(json);
});

final reportTrendProvider = FutureProvider<List<ReportTrendPoint>>((ref) async {
  final range = ref.watch(reportsRangeProvider);
  if (ref.watch(isLocalModeProvider)) {
    return _reportTrendLocal(ref, range);
  }
  final api = ref.watch(syncApiProvider);
  final bookId = ref.watch(selectedBookIdProvider);
  final rows = await api.reportTrend(bookId: bookId, months: range.monthCount);
  return rows.map(ReportTrendPoint.fromJson).toList();
});

final reportBudgetProvider =
    FutureProvider<List<ReportBudgetItem>>((ref) async {
  if (ref.watch(isLocalModeProvider)) {
    return _reportBudgetLocal(ref);
  }
  final api = ref.watch(syncApiProvider);
  final bookId = ref.watch(selectedBookIdProvider);
  final month = ref.watch(selectedMonthProvider);
  final monthStr =
      '${month.year.toString().padLeft(4, '0')}-${month.month.toString().padLeft(2, '0')}';
  final json = await api.reportBudget(bookId: bookId, month: monthStr);
  final items = (json['items'] as List? ?? const [])
      .map(
          (e) => ReportBudgetItem.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
  items.sort((a, b) => b.ratio.compareTo(a.ratio));
  return items;
});

final reportLoadingProvider = Provider<bool>((ref) {
  return ref.watch(reportSummaryProvider).isLoading ||
      ref.watch(reportTrendProvider).isLoading ||
      ref.watch(reportBudgetProvider).isLoading;
});

// ---------------------------------------------------------------------------
// Local-mode report implementations (no remote API)
// ---------------------------------------------------------------------------

ReportSummary _reportSummaryLocal(Ref ref, ReportsRange range) {
  if (!range.isMultiMonth) {
    final summary = ref.watch(monthlyLedgerSummaryProvider).maybeWhen(
          data: (s) => s,
          orElse: () => MonthlyLedgerSummary(
            incomeMinor: BigInt.zero,
            expenseMinor: BigInt.zero,
            transactionCount: 0,
          ),
        );
    final categories = ref.watch(categoryReportProvider).maybeWhen(
          data: (rows) => rows
              .map((r) => ReportCategory(
                    name: r.name,
                    amountMinor: r.amount,
                    currency: 'CNY',
                  ))
              .toList(),
          orElse: () => <ReportCategory>[],
        );
    return ReportSummary(
      incomeMinor: summary.incomeMinor,
      expenseMinor: summary.expenseMinor,
      netMinor: summary.balanceMinor,
      baseCurrency: 'CNY',
      categories: categories,
      plan: 'local',
    );
  }
  final aggregates = ref.watch(localReportTrendProvider).maybeWhen(
        data: (points) => points,
        orElse: () => const <ReportTrendPoint>[],
      );
  var income = BigInt.zero;
  var expense = BigInt.zero;
  for (final p in aggregates) {
    income += p.incomeMinor;
    expense += p.expenseMinor;
  }
  return ReportSummary(
    incomeMinor: income,
    expenseMinor: expense,
    netMinor: income - expense,
    baseCurrency: 'CNY',
    categories: const [],
    plan: 'local',
  );
}

List<ReportTrendPoint> _reportTrendLocal(Ref ref, ReportsRange range) {
  return ref.watch(localReportTrendProvider).maybeWhen(
        data: (points) {
          final count = range.monthCount;
          if (points.length == count) return points;
          if (points.length > count) {
            return points.sublist(points.length - count);
          }
          return points;
        },
        orElse: () => const <ReportTrendPoint>[],
      );
}

List<ReportBudgetItem> _reportBudgetLocal(Ref ref) {
  final progress = ref.watch(localMonthBudgetProgressProvider).maybeWhen(
        data: (rows) => rows,
        orElse: () => <LocalBudgetProgress>[],
      );
  return progress
      .map(
        (p) => ReportBudgetItem(
          id: p.budget.id,
          name: p.budget.name,
          budgetMinor: p.budget.amountMinor,
          actualMinor: p.spent,
          currency: 'CNY',
          status: _localBudgetStatus(p.spent, p.budget.amountMinor),
        ),
      )
      .toList();
}

String _localBudgetStatus(BigInt actual, BigInt budget) {
  if (budget <= BigInt.zero) return 'ok';
  final ratio =
      double.parse(actual.toString()) / double.parse(budget.toString());
  if (ratio > 1.0) return 'over';
  if (ratio > 0.9) return 'ok';
  return 'under';
}
