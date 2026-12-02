import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

class Users extends Table {
  TextColumn get id => text()();
  TextColumn get username => text().unique()();
  TextColumn get name => text()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get bio => text().nullable()();
  IntColumn get postCount => integer().withDefault(const Constant(0))();
  IntColumn get followerCount => integer().withDefault(const Constant(0))();
  IntColumn get followingCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Posts extends Table {
  TextColumn get id => text()();
  @ReferenceName('authoredPosts')
  TextColumn get userId =>
      text().references(Users, #id, onDelete: KeyAction.cascade)();
  TextColumn get caption => text()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get likeCount => integer().withDefault(const Constant(0))();
  IntColumn get commentCount => integer().withDefault(const Constant(0))();
  @ReferenceName('latestLikedPosts')
  TextColumn get latestLikerId =>
      text().nullable().references(Users, #id, onDelete: KeyAction.setNull)();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class PostMedia extends Table {
  TextColumn get id => text()();
  TextColumn get postId =>
      text().references(Posts, #id, onDelete: KeyAction.cascade)();
  TextColumn get mediaUrl => text()();
  TextColumn get mediaType => text()();
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {postId, position},
  ];

  @override
  List<String> get customConstraints => [
    "CHECK (media_type IN ('image', 'video'))",
    'CHECK (position >= 0)',
  ];
}

class FeedItems extends Table {
  TextColumn get currentUserId =>
      text().references(Users, #id, onDelete: KeyAction.cascade)();
  TextColumn get postId =>
      text().references(Posts, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
  BoolColumn get isLikedByCurrentUser =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {currentUserId, postId};

  @override
  List<String> get customConstraints => ['CHECK (position >= 0)'];
}

class DirectItems extends Table {
  @ReferenceName('directLists')
  TextColumn get currentUserId =>
      text().references(Users, #id, onDelete: KeyAction.cascade)();
  TextColumn get conversationId => text()();
  DateTimeColumn get conversationCreatedAt => dateTime()();
  @ReferenceName('directParticipants')
  TextColumn get otherParticipantId =>
      text().references(Users, #id, onDelete: KeyAction.cascade)();
  TextColumn get latestMessageId => text().nullable()();
  TextColumn get latestMessageSenderId => text().nullable()();
  TextColumn get latestMessageText => text().nullable()();
  DateTimeColumn get latestMessageCreatedAt => dateTime().nullable()();
  IntColumn get position => integer()();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {currentUserId, conversationId};
}

@DriftDatabase(tables: [Users, Posts, PostMedia, FeedItems, DirectItems])
class AppDatabase extends _$AppDatabase {
  static final AppDatabase instance = AppDatabase();

  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'my_database',
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),
    );
  }
}
