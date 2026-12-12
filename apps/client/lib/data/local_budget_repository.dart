import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'database.dart';
import 'ledger_repository.dart';

class LocalBudgetRecord {
  const LocalBudgetRecord({
    required this.id,
    required this.bookId,
    required this.name,
    required this.amountMinor,
    required this.categoryAccountId,
    required this.createdAt,
  });

  final String id;
  final String bookId;
  final String name;
  final BigInt amountMinor;
  final String categoryAccountId;
  final DateTime createdAt;
}

class LocalBudgetRepository {
  LocalBudgetRepository(this._db);

  final AppDatabase _db;

  Future<List<LocalBudgetRecord>> list(String bookId) async {
    final rows = await _db.customSelect(
      'SELECT * FROM local_budgets WHERE book_id = ? ORDER BY created_at DESC',
      variables: [Variable<String>(bookId)],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _map(row)];
  }

  Future<LocalBudgetRecord> insert({
    required String bookId,
    required String name,
    required BigInt amountMinor,
    required String categoryAccountId,
    String? id,
  }) async {
    final record = LocalBudgetRecord(
      id: id ?? const Uuid().v4(),
      bookId: bookId,
      name: name,
      amountMinor: amountMinor,
      categoryAccountId: categoryAccountId,
      createdAt: DateTime.now().toUtc(),
    );
    await _db.customStatement(
      '''
INSERT INTO local_budgets
  (id, book_id, name, amount_minor, category_account_id, created_at)
VALUES (?, ?, ?, ?, ?, ?)
''',
      [
        record.id,
        record.bookId,
        record.name,
        record.amountMinor.toString(),
        record.categoryAccountId,
        record.createdAt.millisecondsSinceEpoch,
      ],
    );
    return record;
  }

  Future<LocalBudgetRecord?> get({
    required String id,
    required String bookId,
  }) async {
    final row = await _db.customSelect(
      'SELECT * FROM local_budgets WHERE id = ? AND book_id = ?',
      variables: [Variable<String>(id), Variable<String>(bookId)],
      readsFrom: {},
    ).getSingleOrNull();
    return row == null ? null : _map(row);
  }

  Future<void> update({
    required String id,
    required String bookId,
    required String name,
    required BigInt amountMinor,
    required String categoryAccountId,
  }) async {
    final updated = await _db.customUpdate(
      '''
UPDATE local_budgets
SET name = ?, amount_minor = ?, category_account_id = ?
WHERE id = ? AND book_id = ?
''',
      variables: [
        Variable<String>(name),
        Variable<String>(amountMinor.toString()),
        Variable<String>(categoryAccountId),
        Variable<String>(id),
        Variable<String>(bookId),
      ],
      updates: {},
    );
    if (updated != 1) {
      throw StateError('budget not found');
    }
  }

  Future<void> delete(String id) {
    return _db.customStatement(
      'DELETE FROM local_budgets WHERE id = ?',
      [id],
    );
  }

  Future<void> deleteForBook({
    required String id,
    required String bookId,
  }) async {
    final deleted = await _db.customUpdate(
      'DELETE FROM local_budgets WHERE id = ? AND book_id = ?',
      variables: [Variable<String>(id), Variable<String>(bookId)],
      updates: {},
    );
    if (deleted != 1) {
      throw StateError('budget not found');
    }
  }

  /// Bulk-read every budget across all books. Used by
  /// backup/restore so a single call covers every book.
  Future<List<LocalBudgetRecord>> listAll() async {
    final rows = await _db.customSelect(
      'SELECT * FROM local_budgets ORDER BY created_at DESC',
      readsFrom: {},
    ).get();
    return [for (final row in rows) _map(row)];
  }

  /// Wipe every local budget. Used by [BackupService.wipeLocalData].
  Future<void> deleteAll() {
    return _db.customStatement('DELETE FROM local_budgets', const []);
  }

  /// Re-insert a [LocalBudgetRecord] from a JSON-shaped map. Used by
  /// [BackupService.restore] so the on-disk payload round-trips without
  /// reshaping.
  Future<void> insertRaw(Map<String, dynamic> raw) async {
    final amountMinor = BigInt.parse(raw['amountMinor'] as String);
    await _db.customStatement(
      '''
INSERT INTO local_budgets
  (id, book_id, name, amount_minor, category_account_id, created_at)
VALUES (?, ?, ?, ?, ?, ?)
''',
      [
        raw['id'] as String,
        raw['bookId'] as String,
        raw['name'] as String,
        amountMinor.toString(),
        raw['categoryAccountId'] as String,
        DateTime.parse(raw['createdAt'] as String)
            .toUtc()
            .millisecondsSinceEpoch,
      ],
    );
  }

  LocalBudgetRecord _map(QueryRow row) {
    return LocalBudgetRecord(
      id: row.read<String>('id'),
      bookId: row.read<String>('book_id'),
      name: row.read<String>('name'),
      amountMinor: BigInt.parse(row.read<String>('amount_minor')),
      categoryAccountId: row.read<String>('category_account_id'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
    );
  }
}

BigInt spentForBudget({
  required LocalBudgetRecord budget,
  required Iterable<TransactionSummary> transactions,
  required Map<String, String?> parentById,
}) {
  var spent = BigInt.zero;
  for (final tx in transactions) {
    if (tx.kind != TransactionSummaryKind.expense) continue;
    if (!_matchesCategory(
      tx.categoryAccountId ?? '',
      budget.categoryAccountId,
      parentById,
    )) {
      continue;
    }
    spent += tx.amountMinor;
  }
  return spent;
}

bool _matchesCategory(
  String transactionCategoryId,
  String budgetCategoryId,
  Map<String, String?> parentById,
) {
  if (budgetCategoryId.isEmpty) return true;
  var current = transactionCategoryId;
  while (true) {
    if (current == budgetCategoryId) return true;
    final parent = parentById[current];
    if (parent == null || parent.isEmpty) return false;
    current = parent;
  }
}
