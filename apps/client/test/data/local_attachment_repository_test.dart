import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/local_attachment_repository.dart';

void main() {
  late AppDatabase db;
  late LocalAttachmentRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = LocalAttachmentRepository(
      db,
      byteStore: MemoryAttachmentByteStore(),
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<LocalAttachmentRecord> insertAttachment({
    required String id,
    String bookId = 'book-a',
    String transactionId = 'tx-1',
  }) {
    return repository.insert(
      id: id,
      bookId: bookId,
      transactionId: transactionId,
      fileName: '$id.jpg',
      mime: 'image/jpeg',
      relativePath: 'attachments/$id',
    );
  }

  test('get returns the attachment for its own book', () async {
    final inserted = await insertAttachment(id: 'att-1');

    final loaded = await repository.get(id: 'att-1', bookId: 'book-a');

    expect(loaded, isNotNull);
    expect(loaded!.id, inserted.id);
    expect(loaded.bookId, 'book-a');
    expect(loaded.transactionId, 'tx-1');
  });

  test('get is scoped to the requested book', () async {
    await insertAttachment(id: 'att-1', bookId: 'book-a');

    expect(await repository.get(id: 'att-1', bookId: 'book-b'), isNull);
  });

  test('deleteForBook only deletes the matching book row', () async {
    await insertAttachment(id: 'att-a', bookId: 'book-a');
    await insertAttachment(id: 'att-b', bookId: 'book-b');

    await repository.deleteForBook(id: 'att-a', bookId: 'book-b');
    expect(await repository.get(id: 'att-a', bookId: 'book-a'), isNotNull);
    expect(await repository.get(id: 'att-b', bookId: 'book-b'), isNotNull);

    await repository.deleteForBook(id: 'att-a', bookId: 'book-a');
    expect(await repository.get(id: 'att-a', bookId: 'book-a'), isNull);
    expect(await repository.list(bookId: 'book-a'), isEmpty);
    expect(await repository.list(bookId: 'book-b'), hasLength(1));
  });
}
