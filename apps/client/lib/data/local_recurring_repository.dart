import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../application/recurring_date.dart';
import 'database.dart';

class LocalRecurringRule {
  const LocalRecurringRule({
    required this.id,
    required this.bookId,
    required this.name,
    required this.kind,
    required this.amountMinor,
    required this.categoryAccountId,
    required this.accountId,
    required this.dayOfMonth,
    required this.nextRunDate,
    required this.active,
    required this.createdAt,
  });

  final String id;
  final String bookId;
  final String name;
  final String kind;
  final BigInt amountMinor;
  final String categoryAccountId;
  final String accountId;
  final int dayOfMonth;
  final String nextRunDate;
  final bool active;
  final DateTime createdAt;
}

class LocalRecurringRepository {
  LocalRecurringRepository(this._db);

  final AppDatabase _db;

  Future<List<LocalRecurringRule>> list(String bookId) async {
    final rows = await _db.customSelect(
      'SELECT * FROM local_recurring_rules WHERE book_id = ? ORDER BY created_at DESC',
      variables: [Variable<String>(bookId)],
      readsFrom: {},
    ).get();
    return [for (final row in rows) _map(row)];
  }

  Future<List<LocalRecurringRule>> due(String bookId, DateTime now) async {
    final rules = await list(bookId);
    return [
      for (final rule in rules)
        if (rule.active && RecurringDate.isDue(rule.nextRunDate, now)) rule,
    ];
  }

  Future<LocalRecurringRule> insert({
    required String bookId,
    required String name,
    required String kind,
    required BigInt amountMinor,
    required String categoryAccountId,
    required String accountId,
    required int dayOfMonth,
  }) async {
    final day = dayOfMonth.clamp(1, 31);
    final record = LocalRecurringRule(
      id: const Uuid().v4(),
      bookId: bookId,
      name: name,
      kind: kind,
      amountMinor: amountMinor,
      categoryAccountId: categoryAccountId,
      accountId: accountId,
      dayOfMonth: day,
      nextRunDate: RecurringDate.nextMonthlyDate(
        from: DateTime.now(),
        dayOfMonth: day,
      ),
      active: true,
      createdAt: DateTime.now().toUtc(),
    );
    await _db.customStatement(
      '''
INSERT INTO local_recurring_rules
  (id, book_id, name, kind, amount_minor, category_account_id, account_id,
   day_of_month, next_run_date, active, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      [
        record.id,
        record.bookId,
        record.name,
        record.kind,
        record.amountMinor.toString(),
        record.categoryAccountId,
        record.accountId,
        record.dayOfMonth,
        record.nextRunDate,
        record.active ? 1 : 0,
        record.createdAt.millisecondsSinceEpoch,
      ],
    );
    return record;
  }

  /// Load a single rule scoped to [bookId]. Returns `null` when the id
  /// does not exist in that book.
  Future<LocalRecurringRule?> get({
    required String id,
    required String bookId,
  }) async {
    final rows = await _db.customSelect(
      '''
SELECT * FROM local_recurring_rules
WHERE id = ? AND book_id = ?
LIMIT 1
''',
      variables: [Variable<String>(id), Variable<String>(bookId)],
      readsFrom: {},
    ).get();
    return rows.isEmpty ? null : _map(rows.single);
  }

  /// Update an existing rule scoped to [bookId]. Omitted fields keep
  /// their current value. When [dayOfMonth] actually changes,
  /// `next_run_date` is recomputed from today; otherwise the existing
  /// schedule is preserved.
  ///
  /// Returns the updated rule, or `null` when the id does not exist in
  /// [bookId].
  Future<LocalRecurringRule?> update({
    required String id,
    required String bookId,
    String? name,
    String? kind,
    BigInt? amountMinor,
    String? categoryAccountId,
    String? accountId,
    int? dayOfMonth,
    bool? active,
  }) async {
    final existing = await get(id: id, bookId: bookId);
    if (existing == null) return null;

    final nextDay = dayOfMonth?.clamp(1, 31) ?? existing.dayOfMonth;
    final dayChanged = dayOfMonth != null && nextDay != existing.dayOfMonth;
    final updated = LocalRecurringRule(
      id: existing.id,
      bookId: existing.bookId,
      name: name ?? existing.name,
      kind: kind ?? existing.kind,
      amountMinor: amountMinor ?? existing.amountMinor,
      categoryAccountId: categoryAccountId ?? existing.categoryAccountId,
      accountId: accountId ?? existing.accountId,
      dayOfMonth: nextDay,
      nextRunDate: dayChanged
          ? RecurringDate.nextMonthlyDate(
              from: DateTime.now(),
              dayOfMonth: nextDay,
            )
          : existing.nextRunDate,
      active: active ?? existing.active,
      createdAt: existing.createdAt,
    );
    await _db.customStatement(
      '''
UPDATE local_recurring_rules
SET name = ?,
    kind = ?,
    amount_minor = ?,
    category_account_id = ?,
    account_id = ?,
    day_of_month = ?,
    next_run_date = ?,
    active = ?
WHERE id = ? AND book_id = ?
''',
      [
        updated.name,
        updated.kind,
        updated.amountMinor.toString(),
        updated.categoryAccountId,
        updated.accountId,
        updated.dayOfMonth,
        updated.nextRunDate,
        updated.active ? 1 : 0,
        updated.id,
        updated.bookId,
      ],
    );
    return updated;
  }

  Future<void> setActive(String id, bool active) {
    return _db.customStatement(
      'UPDATE local_recurring_rules SET active = ? WHERE id = ?',
      [active ? 1 : 0, id],
    );
  }

  Future<void> setActiveForBook({
    required String id,
    required String bookId,
    required bool active,
  }) {
    return _db.customStatement(
      'UPDATE local_recurring_rules SET active = ? WHERE id = ? AND book_id = ?',
      [active ? 1 : 0, id, bookId],
    );
  }

  Future<void> advance(LocalRecurringRule rule) {
    return _db.customStatement(
      'UPDATE local_recurring_rules SET next_run_date = ? WHERE id = ?',
      [RecurringDate.advanceOneMonth(rule.nextRunDate, rule.dayOfMonth), rule.id],
    );
  }

  Future<void> delete(String id) {
    return _db.customStatement(
      'DELETE FROM local_recurring_rules WHERE id = ?',
      [id],
    );
  }

  Future<void> deleteForBook({
    required String id,
    required String bookId,
  }) {
    return _db.customStatement(
      'DELETE FROM local_recurring_rules WHERE id = ? AND book_id = ?',
      [id, bookId],
    );
  }

  /// Bulk-read every recurring rule across all books. Used by
  /// backup/restore so a single call covers every book.
  Future<List<LocalRecurringRule>> listAll() async {
    final rows = await _db.customSelect(
      'SELECT * FROM local_recurring_rules ORDER BY created_at DESC',
      readsFrom: {},
    ).get();
    return [for (final row in rows) _map(row)];
  }

  /// Wipe every recurring rule. Used by [BackupService.wipeLocalData] so a
  /// data-reset leaves no local bookkeeping behind.
  Future<void> deleteAll() {
    return _db.customStatement('DELETE FROM local_recurring_rules', const []);
  }

  /// Re-insert a [LocalRecurringRule] from a JSON-shaped map. Used by
  /// [BackupService.restore] so the on-disk payload round-trips without
  /// reshaping.
  Future<void> insertRaw(Map<String, dynamic> raw) async {
    final amountMinor = BigInt.parse(raw['amountMinor'] as String);
    final active = (raw['active'] as bool?) ?? true;
    await _db.customStatement(
      '''
INSERT INTO local_recurring_rules
  (id, book_id, name, kind, amount_minor, category_account_id, account_id,
   day_of_month, next_run_date, active, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''',
      [
        raw['id'] as String,
        raw['bookId'] as String,
        raw['name'] as String,
        raw['kind'] as String,
        amountMinor.toString(),
        raw['categoryAccountId'] as String,
        raw['accountId'] as String,
        (raw['dayOfMonth'] as num).toInt(),
        raw['nextRunDate'] as String,
        active ? 1 : 0,
        DateTime.parse(raw['createdAt'] as String)
            .toUtc()
            .millisecondsSinceEpoch,
      ],
    );
  }

  LocalRecurringRule _map(QueryRow row) {
    return LocalRecurringRule(
      id: row.read<String>('id'),
      bookId: row.read<String>('book_id'),
      name: row.read<String>('name'),
      kind: row.read<String>('kind'),
      amountMinor: BigInt.parse(row.read<String>('amount_minor')),
      categoryAccountId: row.read<String>('category_account_id'),
      accountId: row.read<String>('account_id'),
      dayOfMonth: row.read<int>('day_of_month'),
      nextRunDate: row.read<String>('next_run_date'),
      active: row.read<int>('active') == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
    );
  }
}
