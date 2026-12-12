import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerly_client/application/ledger_app_service.dart';
import 'package:ledgerly_client/data/database.dart';
import 'package:ledgerly_client/data/ledger_repository.dart';
import 'package:ledgerly_client/domain/ids.dart';

void main() {
  late AppDatabase database;
  late LedgerRepository repository;
  late LedgerAppService service;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    repository = LedgerRepository(
      database,
      deviceIdLoader: () async => 'account-uniqueness-device',
    );
    await repository.seedIfEmpty();
    service = LedgerAppService(repository);
  });

  tearDown(() => database.close());

  test('rejects create when the normalized name already exists', () async {
    await repository.createLocalAccount(
      id: 'account-travel',
      bookId: defaultBookId,
      name: ' Travel Wallet ',
      type: 'asset',
    );

    await expectLater(
      repository.createLocalAccount(
        id: 'account-travel-duplicate',
        bookId: defaultBookId,
        name: 'travel wallet',
        type: 'asset',
      ),
      throwsA(
        isA<AccountNameConflictException>().having(
          (error) => error.message,
          'message',
          contains('已存在'),
        ),
      ),
    );

    final accounts = await repository.listAccounts(defaultBookId);
    expect(
      accounts.where((account) => account.id == 'account-travel-duplicate'),
      isEmpty,
    );
    final pending = await repository.listPending(defaultBookId);
    expect(
      pending
          .where((mutation) => mutation.entityId == 'account-travel-duplicate'),
      isEmpty,
    );
  });

  test('allows the same name across account types and books', () async {
    await repository.createLocalAccount(
      id: 'account-liability',
      bookId: defaultBookId,
      name: 'Travel Wallet',
      type: 'liability',
    );
    await repository.createLocalAccount(
      id: 'account-asset',
      bookId: defaultBookId,
      name: 'travel wallet',
      type: 'asset',
    );

    final book = await repository.createBook(name: 'Second Book');
    await repository.createLocalAccount(
      id: 'account-other-book',
      bookId: book.id,
      name: 'Travel Wallet',
      type: 'asset',
    );

    final accounts = await repository.listAccounts(book.id);
    expect(
      accounts.where((account) => account.id == 'account-other-book'),
      hasLength(1),
    );
  });

  test('rejects rename to a duplicate but allows normalizing itself', () async {
    await repository.createLocalAccount(
      id: 'account-a',
      bookId: defaultBookId,
      name: 'Alpha',
      type: 'asset',
    );
    await repository.createLocalAccount(
      id: 'account-b',
      bookId: defaultBookId,
      name: 'Beta',
      type: 'asset',
    );

    await expectLater(
      repository.renameLocalAccount(id: 'account-b', name: ' alpha '),
      throwsA(isA<AccountNameConflictException>()),
    );
    await repository.renameLocalAccount(id: 'account-a', name: 'ALPHA');

    final accounts = await repository.listAccounts(defaultBookId);
    final byId = {for (final account in accounts) account.id: account};
    expect(byId['account-a']?.name, 'ALPHA');
    expect(byId['account-b']?.name, 'Beta');
  });

  test('keeps one account when duplicate creates race', () async {
    Future<bool> tryCreate(String id) async {
      try {
        await repository.createLocalAccount(
          id: id,
          bookId: defaultBookId,
          name: 'Race Account',
          type: 'asset',
        );
        return true;
      } on AccountNameConflictException {
        return false;
      }
    }

    final outcomes = await Future.wait([
      tryCreate('account-race-1'),
      tryCreate('account-race-2'),
    ]);

    expect(outcomes.where((created) => created), hasLength(1));
    final accounts = await repository.listAccounts(defaultBookId);
    expect(
      accounts.where(
        (account) =>
            account.id == 'account-race-1' || account.id == 'account-race-2',
      ),
      hasLength(1),
    );
  });

  test('surfaces account conflicts as readable argument errors', () async {
    await service.createAccount(name: ' Savings ', type: 'asset');

    await expectLater(
      service.createAccount(name: 'savings', type: 'asset'),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message?.toString(),
          'message',
          contains('已存在'),
        ),
      ),
    );

    await service.createAccount(name: 'Daily', type: 'asset');
    final daily = (await repository.listAccounts(defaultBookId))
        .singleWhere((account) => account.name == 'Daily');
    await expectLater(
      service.renameAccount(accountId: daily.id, name: ' savings '),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message?.toString(),
          'message',
          contains('已存在'),
        ),
      ),
    );
  });

  test('does not let account checks break category workflows', () async {
    await service.createAccount(name: 'Groceries', type: 'asset');
    final categoryId = await service.createCategory(
      name: 'Groceries',
      type: 'expense',
    );

    await expectLater(
      service.createCategory(name: ' groceries ', type: 'expense'),
      throwsA(isA<CategoryValidationException>()),
    );

    final otherCategoryId = await service.createCategory(
      name: 'Dining',
      type: 'expense',
    );
    await expectLater(
      repository.updateLocalCategory(
        id: otherCategoryId,
        name: ' groceries ',
        parentAccountId: null,
      ),
      throwsA(isA<AccountNameConflictException>()),
    );

    final category = (await repository.listAccounts(defaultBookId))
        .singleWhere((account) => account.id == categoryId);
    expect(category.name, 'Groceries');
  });
}
