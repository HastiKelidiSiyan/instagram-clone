import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:instagram_clone/data_source/local_data_source.dart';
import 'package:instagram_clone/data_source/remote_data_source.dart';
import 'package:instagram_clone/database/database.dart';
import 'package:instagram_clone/models/app_failure.dart';
import 'package:instagram_clone/models/conversation_model.dart';
import 'package:instagram_clone/models/domain/direct_conversation_item.dart';
import 'package:instagram_clone/models/domain/message_with_sender.dart';
import 'package:instagram_clone/models/message_model.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/repositories/conversation_repository.dart';
import 'package:instagram_clone/services/connection_availability.dart';
import 'package:instagram_clone/ui/directs_screen.dart';
import 'package:instagram_clone/widgets/direct_list_item.dart';

void main() {
  late AppDatabase database;
  late LocalDataSource local;
  late DirectRemote remote;
  late DirectConnection connection;
  late ConversationRepository repository;
  final me = user('me');

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    local = LocalDataSource(database);
    remote = DirectRemote(me);
    connection = DirectConnection();
    repository = ConversationRepository(
      remoteDataSource: remote,
      localDataSource: local,
      connectivityResult: connection,
    );
  });

  tearDown(() async {
    await database.close();
  });

  test(
    'saved list preserves names, avatars, preview metadata and ordering',
    () async {
      await local.saveDirectConversationItems(me, [
        direct('second'),
        direct('first'),
      ]);
      final saved = await local.getDirectConversationItems(me.id);
      expect(saved.map((item) => item.conversation.id), ['second', 'first']);
      expect(saved.first.otherParticipant.name, 'Sara Name');
      expect(saved.first.otherParticipant.username, 'sara_handle');
      expect(
        saved.first.otherParticipant.avatarUrl,
        'https://example.com/sara.jpg',
      );
      expect(saved.first.latestMessage!.id, 'second-message');
      expect(saved.first.latestMessage!.conversationId, 'second');
      expect(saved.first.latestMessage!.senderId, 'sara');
      expect(saved.first.latestMessage!.text, 'Hello');
      expect(
        saved.first.latestMessage!.createdAt.isAtSameMomentAs(
          DateTime.utc(2026, 12, 1, 12),
        ),
        isTrue,
      );
      expect(
        saved.first.conversation.createdAt.isAtSameMomentAs(
          DateTime.utc(2026, 12, 1),
        ),
        isTrue,
      );
      expect(
        await database.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
    },
  );

  test('refresh replaces the preview and removes old conversations', () async {
    await local.saveDirectConversationItems(me, [direct('c1'), direct('old')]);
    await local.saveDirectConversationItems(me, [
      direct('c1', text: 'Updated'),
    ]);
    final saved = await local.getDirectConversationItems(me.id);
    expect(saved.length, 1);
    expect(saved.single.latestMessage!.text, 'Updated');
  });

  test('conversation with no message clears an old preview', () async {
    await local.saveDirectConversationItems(me, [direct('c1')]);
    await local.saveDirectConversationItems(me, [
      direct('c1', withMessage: false),
    ]);
    expect(
      (await local.getDirectConversationItems(me.id)).single.latestMessage,
      isNull,
    );
  });

  test(
    'the same conversation can have a different participant for each account',
    () async {
      final otherAccount = user('sara');
      await local.saveDirectConversationItems(me, [direct('c1')]);
      await local.saveDirectConversationItems(otherAccount, [
        DirectConversationItem(
          conversation: direct('c1').conversation,
          otherParticipant: me,
          latestMessage: direct('c1').latestMessage,
          activeStory: null,
        ),
      ]);
      expect(
        (await local.getDirectConversationItems(
          me.id,
        )).single.otherParticipant.id,
        'sara',
      );
      expect(
        (await local.getDirectConversationItems(
          'sara',
        )).single.otherParticipant.id,
        'me',
      );
      await local.saveDirectConversationItems(me, []);
      expect(await local.getDirectConversationItems(me.id), isEmpty);
      expect((await local.getDirectConversationItems('sara')).length, 1);
    },
  );

  test(
    'failed replacement rolls back the previous conversation list',
    () async {
      await local.saveDirectConversationItems(me, [direct('old')]);
      await expectLater(
        local.saveDirectConversationItems(me, [direct('new'), direct('new')]),
        throwsA(isA<Exception>()),
      );
      expect(
        (await local.getDirectConversationItems(me.id)).single.conversation.id,
        'old',
      );
    },
  );

  test(
    'offline reads never request the network or expose another account list',
    () async {
      await local.saveDirectConversationItems(me, [direct('c1')]);
      connection.connected = false;
      expect(
        (await repository.getDirectConversationItems(
          me.id,
        )).single.conversation.id,
        'c1',
      );
      expect(await repository.getDirectConversationItems('unknown'), isEmpty);
      expect(remote.directCalls, 0);
    },
  );

  test(
    'online fetch caches its owner and a successful empty refresh clears the list',
    () async {
      remote.items = [direct('c1')];
      await repository.getDirectConversationItems(me.id);
      expect((await local.getUser(me.id))!.id, me.id);
      expect((await local.getDirectConversationItems(me.id)).length, 1);
      remote.items = [];
      await repository.getDirectConversationItems(me.id);
      expect(await local.getDirectConversationItems(me.id), isEmpty);
    },
  );

  test(
    'connection failure falls back but authorization errors are not hidden',
    () async {
      await local.saveDirectConversationItems(me, [direct('c1')]);
      for (final failure in [const NetworkFailure(), const TimeoutFailure()]) {
        remote.failure = failure;
        expect(
          (await repository.getDirectConversationItems(
            me.id,
          )).single.conversation.id,
          'c1',
        );
      }
      remote.failure = const UnauthorizedFailure();
      await expectLater(
        repository.getDirectConversationItems(me.id),
        throwsA(isA<UnauthorizedFailure>()),
      );
      remote.failure = const NetworkFailure();
      await expectLater(
        repository.getDirectConversationItems('uncached'),
        throwsA(isA<NetworkFailure>()),
      );
    },
  );

  test(
    'message history is neither saved nor returned from the preview cache',
    () async {
      await local.saveDirectConversationItems(me, [direct('c1')]);
      final tables = await database
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'messages'",
          )
          .get();
      expect(tables, isEmpty);
      connection.connected = false;
      expect(await repository.getConversationMessages('c1'), isEmpty);
      expect(remote.messageCalls, 0);
      connection.connected = true;
      await repository.getConversationMessages('c1');
      expect(remote.messageCalls, 1);
    },
  );

  test('logout cache clearing includes direct entries', () async {
    await local.saveDirectConversationItems(me, [direct('c1')]);
    await local.clearCache();
    expect(await database.select(database.directItems).get(), isEmpty);
    expect(await database.select(database.users).get(), isEmpty);
  });

  test(
    'remote model keeps the other participant full name and latest message',
    () {
      final data = {
        'conversation': {
          'id': 'c1',
          'created_at': DateTime.utc(2026, 12, 1).toIso8601String(),
          'members': [
            {'user_id': me.id, 'profile': me.toJson()},
            {'user_id': 'sara', 'profile': user('sara').toJson()},
          ],
          'messages': [direct('c1').latestMessage!.toJson()],
        },
      };
      final item = DirectConversationItem.fromJson(data, currentUserId: me.id);
      expect(item.otherParticipant.name, 'Sara Name');
      expect(item.otherParticipant.username, 'sara_handle');
      expect(item.latestMessage!.text, 'Hello');
    },
  );

  testWidgets('row shows the full name, avatar and last message', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectListItem(
            item: direct('c1'),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('Sara Name'), findsOneWidget);
    expect(find.text('sara_handle'), findsNothing);
    expect(find.text('Hello'), findsOneWidget);
    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
          .imageUrl,
      'https://example.com/sara.jpg',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('row falls back to username and handles an empty conversation', (
    tester,
  ) async {
    final item = DirectConversationItem(
      conversation: direct('c1').conversation,
      otherParticipant: UserModel(
        id: 'sara',
        username: 'sara_handle',
        name: '',
        avatarUrl: null,
        bio: null,
        createdAt: DateTime.utc(2026, 12, 1),
      ),
      latestMessage: null,
      activeStory: null,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DirectListItem(item: item, onTap: () {}),
        ),
      ),
    );
    expect(find.text('sara_handle'), findsOneWidget);
    expect(find.text('Start a conversation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Directs shows saved items before fresh ones and handles empty refresh',
    (tester) async {
      final displayed = DisplayedDirects(local, [direct('saved')]);
      await tester.pumpWidget(
        MaterialApp(
          home: DirectsScreen(
            currentUser: me,
            conversationRepository: displayed,
          ),
        ),
      );
      await tester.pump();
      expect(
        tester
            .widget<DirectListItem>(find.byType(DirectListItem))
            .item
            .conversation
            .id,
        'saved',
      );
      displayed.refresh.complete([direct('fresh', text: 'New preview')]);
      await tester.pump();
      expect(find.text('New preview'), findsOneWidget);
      expect(
        tester
            .widget<DirectListItem>(find.byType(DirectListItem))
            .item
            .conversation
            .id,
        'fresh',
      );

      displayed.refresh = Completer<List<DirectConversationItem>>();
      final refreshing = tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      displayed.refresh.complete([]);
      await tester.pump();
      await refreshing;
      expect(find.text('No conversations yet'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

UserModel user(String id) {
  return UserModel(
    id: id,
    username: '${id}_handle',
    name: id == 'sara' ? 'Sara Name' : 'Me',
    avatarUrl: 'https://example.com/$id.jpg',
    bio: null,
    createdAt: DateTime.utc(2026, 12, 1),
  );
}

DirectConversationItem direct(
  String id, {
  String text = 'Hello',
  bool withMessage = true,
}) {
  MessageModel? message;
  if (withMessage) {
    message = MessageModel(
      id: '$id-message',
      conversationId: id,
      senderId: 'sara',
      text: text,
      createdAt: DateTime.utc(2026, 12, 1, 12),
    );
  }
  return DirectConversationItem(
    conversation: ConversationModel(
      id: id,
      createdAt: DateTime.utc(2026, 12, 1),
    ),
    otherParticipant: user('sara'),
    latestMessage: message,
    activeStory: null,
  );
}

class DirectConnection extends ConnectionAvailibility {
  bool connected = true;
  @override
  Future<bool> isConnected() async => connected;
}

class DirectRemote extends RemoteDataSource {
  final UserModel currentUser;
  List<DirectConversationItem> items = [];
  AppFailure? failure;
  int directCalls = 0;
  int messageCalls = 0;
  DirectRemote(this.currentUser);

  @override
  Future<UserModel?> getUser(String userId) async => currentUser;

  @override
  Future<List<DirectConversationItem>> getDirectConversationItems(
    String currentUserId,
  ) async {
    directCalls++;
    if (failure != null) throw failure!;
    return items;
  }

  @override
  Future<List<MessageWithSender>> getConversationMessages(
    String conversationId, {
    int limit = 30,
    int offset = 0,
  }) async {
    messageCalls++;
    return [];
  }
}

class DisplayedDirects extends ConversationRepository {
  final List<DirectConversationItem> cachedItems;
  Completer<List<DirectConversationItem>> refresh =
      Completer<List<DirectConversationItem>>();
  DisplayedDirects(LocalDataSource localDataSource, this.cachedItems)
    : super(localDataSource: localDataSource);

  @override
  Future<List<DirectConversationItem>> getCachedDirectConversationItems(
    String currentUserId,
  ) async => cachedItems;

  @override
  Future<List<DirectConversationItem>> getDirectConversationItems(
    String currentUserId,
  ) => refresh.future;
}
