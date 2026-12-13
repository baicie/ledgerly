import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/local_attachment_repository.dart';

void main() {
  late AppDatabase database;
  late LocalAttachmentRepository repository;

  setUp(() {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    repository = LocalAttachmentRepository(
      database,
      byteStore: MemoryAttachmentByteStore(),
    );
  });

  tearDown(() => database.close());

  Future<void> insertTransaction({
    required String id,
    String bookId = 'book-a',
    DateTime? deletedAt,
  }) {
    return database.into(database.transactions).insert(
          TransactionsCompanion.insert(
            id: id,
            bookId: bookId,
            occurredAt: DateTime.utc(2026),
            createdAt: DateTime.utc(2026),
            deletedAt: Value(deletedAt),
          ),
        );
  }

  Future<String> insertTransactionWithEntry({
    required String id,
    String bookId = 'book-a',
    DateTime? deletedAt,
  }) async {
    await insertTransaction(id: id, bookId: bookId, deletedAt: deletedAt);
    await database.into(database.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: '$id-0',
            transactionId: id,
            accountId: 'account-1',
            amountMinor: '100',
            currencyCode: 'CNY',
            entryIndex: 0,
          ),
        );
    return id;
  }

  test('relink moves an attachment to an active transaction in the same book',
      () async {
    await insertTransactionWithEntry(id: 'tx-old');
    await insertTransactionWithEntry(id: 'tx-new');
    await repository.insert(
      id: 'attachment-1',
      bookId: 'book-a',
      transactionId: 'tx-old',
      fileName: 'receipt.jpg',
      mime: 'image/jpeg',
      relativePath: 'attachments/attachment-1',
    );

    final relinked = await repository.relink(
      id: 'attachment-1',
      bookId: 'book-a',
      transactionId: 'tx-new',
    );

    expect(relinked.transactionId, 'tx-new');
    expect(
      (await repository.get(id: 'attachment-1', bookId: 'book-a'))!
          .transactionId,
      'tx-new',
    );
  });

  test('relink rejects deleted or missing targets and keeps the old link',
      () async {
    await insertTransactionWithEntry(id: 'tx-old');
    await insertTransactionWithEntry(
      id: 'tx-deleted',
      deletedAt: DateTime.utc(2026, 2),
    );
    await repository.insert(
      id: 'attachment-2',
      bookId: 'book-a',
      transactionId: 'tx-old',
      fileName: 'receipt.jpg',
      mime: 'image/jpeg',
      relativePath: 'attachments/attachment-2',
    );

    await expectLater(
      repository.relink(
        id: 'attachment-2',
        bookId: 'book-a',
        transactionId: 'tx-deleted',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      (await repository.get(id: 'attachment-2', bookId: 'book-a'))!
          .transactionId,
      'tx-old',
    );

    await expectLater(
      repository.relink(
        id: 'missing-attachment',
        bookId: 'book-a',
        transactionId: 'tx-old',
      ),
      throwsA(isA<StateError>()),
    );
  });
}
