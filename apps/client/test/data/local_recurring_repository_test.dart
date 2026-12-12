import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/application/recurring_date.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/local_recurring_repository.dart';

void main() {
  late AppDatabase db;
  late LocalRecurringRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = LocalRecurringRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<LocalRecurringRule> insertRule({
    String bookId = 'book-a',
    String name = '房租',
    int dayOfMonth = 5,
  }) {
    return repository.insert(
      bookId: bookId,
      name: name,
      kind: 'expense',
      amountMinor: BigInt.from(250000),
      categoryAccountId: 'acc_food',
      accountId: 'acc_cash',
      dayOfMonth: dayOfMonth,
    );
  }

  Future<void> pinNextRunDate(String id, String date) async {
    await db.customStatement(
      'UPDATE local_recurring_rules SET next_run_date = ? WHERE id = ?',
      [date, id],
    );
  }

  test('get returns the rule for its own book', () async {
    final inserted = await insertRule();

    final loaded = await repository.get(id: inserted.id, bookId: 'book-a');

    expect(loaded, isNotNull);
    expect(loaded!.id, inserted.id);
    expect(loaded.bookId, 'book-a');
    expect(loaded.name, '房租');
  });

  test('get is scoped to the requested book', () async {
    final inserted = await insertRule();

    final loaded = await repository.get(id: inserted.id, bookId: 'book-b');

    expect(loaded, isNull);
  });

  test(
      'update changes fields and preserves next_run_date when day is unchanged',
      () async {
    final inserted = await insertRule();
    await pinNextRunDate(inserted.id, '2026-08-15');

    final updated = await repository.update(
      id: inserted.id,
      bookId: 'book-a',
      name: '房贷',
      kind: 'income',
      amountMinor: BigInt.from(999900),
      categoryAccountId: 'acc_other_income',
      accountId: 'acc_bank',
      active: false,
    );

    expect(updated, isNotNull);
    expect(updated!.name, '房贷');
    expect(updated.kind, 'income');
    expect(updated.amountMinor, BigInt.from(999900));
    expect(updated.categoryAccountId, 'acc_other_income');
    expect(updated.accountId, 'acc_bank');
    expect(updated.active, isFalse);
    expect(updated.dayOfMonth, 5);
    expect(updated.nextRunDate, '2026-08-15');

    final reloaded = await repository.get(id: inserted.id, bookId: 'book-a');
    expect(reloaded, isNotNull);
    expect(reloaded!.name, updated.name);
    expect(reloaded.amountMinor, updated.amountMinor);
    expect(reloaded.active, updated.active);
    expect(reloaded.nextRunDate, updated.nextRunDate);
  });

  test('update with the same dayOfMonth keeps the existing schedule', () async {
    final inserted = await insertRule(dayOfMonth: 5);
    await pinNextRunDate(inserted.id, '2026-08-05');

    final updated = await repository.update(
      id: inserted.id,
      bookId: 'book-a',
      dayOfMonth: 5,
    );

    expect(updated, isNotNull);
    expect(updated!.dayOfMonth, 5);
    expect(updated.nextRunDate, '2026-08-05');
  });

  test('update recomputes next_run_date when dayOfMonth changes', () async {
    final inserted = await insertRule(dayOfMonth: 5);
    await pinNextRunDate(inserted.id, '2026-01-05');
    final before = RecurringDate.nextMonthlyDate(
      from: DateTime.now(),
      dayOfMonth: 15,
    );

    final updated = await repository.update(
      id: inserted.id,
      bookId: 'book-a',
      dayOfMonth: 15,
    );

    final after = RecurringDate.nextMonthlyDate(
      from: DateTime.now(),
      dayOfMonth: 15,
    );
    expect(updated, isNotNull);
    expect(updated!.dayOfMonth, 15);
    expect(updated.nextRunDate, anyOf(before, after));
  });

  test('update is scoped to the book and leaves other books untouched',
      () async {
    final inserted = await insertRule();

    final updated = await repository.update(
      id: inserted.id,
      bookId: 'book-b',
      name: '不应生效',
    );

    expect(updated, isNull);
    final reloaded = await repository.get(id: inserted.id, bookId: 'book-a');
    expect(reloaded!.name, '房租');
  });

  test('deleteForBook only deletes the matching book row', () async {
    final inserted = await insertRule();

    await repository.deleteForBook(id: inserted.id, bookId: 'book-b');
    expect(
      await repository.get(id: inserted.id, bookId: 'book-a'),
      isNotNull,
    );

    await repository.deleteForBook(id: inserted.id, bookId: 'book-a');
    expect(
      await repository.get(id: inserted.id, bookId: 'book-a'),
      isNull,
    );
  });

  test('setActiveForBook only updates the matching book row', () async {
    final inserted = await insertRule();

    await repository.setActiveForBook(
      id: inserted.id,
      bookId: 'book-b',
      active: false,
    );
    expect(
      (await repository.get(id: inserted.id, bookId: 'book-a'))!.active,
      isTrue,
    );

    await repository.setActiveForBook(
      id: inserted.id,
      bookId: 'book-a',
      active: false,
    );
    expect(
      (await repository.get(id: inserted.id, bookId: 'book-a'))!.active,
      isFalse,
    );
  });
}
