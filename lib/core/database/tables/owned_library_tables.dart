import 'package:drift/drift.dart';

@DataClassName('LibraryCacheState')
class LibraryCacheStates extends Table {
  TextColumn get ownerId => text()();
  BoolColumn get initialized => boolean().withDefault(const Constant(false))();
  TextColumn get watermark => text().nullable()();
  IntColumn get generation => integer().withDefault(const Constant(0))();
  BoolColumn get active => boolean().withDefault(const Constant(false))();
  TextColumn get feedCursor => text().nullable()();
  BoolColumn get feedNeedsCatchUp =>
      boolean().withDefault(const Constant(false))();
  IntColumn get bootstrapGeneration =>
      integer().withDefault(const Constant(0))();
  BoolColumn get bootstrapPending =>
      boolean().withDefault(const Constant(false))();
  TextColumn get bootstrapCursor => text().nullable()();

  @override
  Set<Column> get primaryKey => {ownerId};
}

@DataClassName('OwnedLibraryEntry')
class OwnedLibraryEntries extends Table {
  TextColumn get ownerId => text().references(LibraryCacheStates, #ownerId)();
  TextColumn get seriesId => text()();
  TextColumn get id => text()();
  TextColumn get state => text()();
  TextColumn get note => text().nullable()();
  RealColumn get progressChapter => real().nullable()();
  RealColumn get progressVolume => real().nullable()();
  RealColumn get numberOfRereads => real().nullable()();
  RealColumn get rating => real().nullable()();
  RealColumn get priority => real().nullable()();
  TextColumn get startDate => text().nullable()();
  TextColumn get finishDate => text().nullable()();
  TextColumn get readLink => text().nullable()();
  BoolColumn get isPrivate => boolean().nullable()();
  TextColumn get listIdsJson => text().nullable()();
  TextColumn get createdAt => text().nullable()();
  TextColumn get updatedAt => text().nullable()();

  @override
  Set<Column> get primaryKey => {ownerId, id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {ownerId, seriesId},
  ];
}

class OwnedLibraryLists extends Table {
  TextColumn get ownerId => text().references(LibraryCacheStates, #ownerId)();
  IntColumn get id => integer()();
  TextColumn get name => text()();
  BoolColumn get isPrivate => boolean()();
  TextColumn get createdAt => text().nullable()();

  @override
  Set<Column> get primaryKey => {ownerId, id};
}

/// Each owner has at most one staged snapshot. Its generation and cursor
/// live in LibraryCacheStates and change in the same transactions as rows.
class LibraryBootstrapRecords extends Table {
  TextColumn get ownerId => text().references(LibraryCacheStates, #ownerId)();
  IntColumn get generation => integer()();
  BoolColumn get isList => boolean()();
  IntColumn get recordKey => integer()();
  TextColumn get payload => text()();

  @override
  Set<Column> get primaryKey => {ownerId, generation, isList, recordKey};
}

/// A successful public batch lookup can omit an inactive or missing ID.
/// Only record omissions after a validated response.
class LibraryCatalogueChecks extends Table {
  TextColumn get seriesId => text()();
  BoolColumn get active => boolean()();
  DateTimeColumn get checkedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {seriesId};
}
