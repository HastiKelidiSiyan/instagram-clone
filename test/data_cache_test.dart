import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:instagram_clone/data_source/local_data_source.dart';
import 'package:instagram_clone/data_source/remote_data_source.dart';
import 'package:instagram_clone/database/database.dart';
import 'package:instagram_clone/models/app_failure.dart';
import 'package:instagram_clone/models/domain/post_item.dart';
import 'package:instagram_clone/models/domain/post_with_media.dart';
import 'package:instagram_clone/models/domain/profile_data.dart';
import 'package:instagram_clone/models/domain/story_item_data.dart';
import 'package:instagram_clone/models/post_media_model.dart';
import 'package:instagram_clone/models/post_model.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/repositories/post_repository.dart';
import 'package:instagram_clone/repositories/auth_repository.dart';
import 'package:instagram_clone/repositories/user_repository.dart';
import 'package:instagram_clone/repositories/story_repository.dart';
import 'package:instagram_clone/services/connection_availability.dart';
import 'package:instagram_clone/ui/profile_screen.dart';
import 'package:instagram_clone/ui/home_screen.dart';
import 'package:instagram_clone/widgets/post_list_item.dart';

void main() {
  late AppDatabase database;
  late LocalDataSource local;
  late FakeRemoteDataSource remote;
  late FakeConnection connection;
  late PostRepository posts;
  late UserRepository users;
  final me = user('me');

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    local = LocalDataSource(database);
    remote = FakeRemoteDataSource()..userResult = me;
    connection = FakeConnection();
    posts = PostRepository(
      remoteDataSource: remote,
      localDataSource: local,
      connectivityResult: connection,
    );
    users = UserRepository(
      remoteDataSource: remote,
      localDataSource: local,
      connectivityResult: connection,
      authRepository: FakeAuthRepository(),
    );
  });

  tearDown(() async {
    await database.close();
  });

  test(
    'feed preserves order, media order, counts, and account-specific likes',
    () async {
      await local.saveFeedItems(me, [item('p2', liked: true), item('p1')]);
      await local.saveFeedItems(user('other'), [item('p2')]);

      final feed = await local.getFeedItems(me.id);
      expect(feed.map((item) => item.post.id), ['p2', 'p1']);
      expect(feed.first.media.map((media) => media.position), [0, 1]);
      expect(feed.first.author.id, 'author');
      expect(feed.first.latestLiker!.id, 'liker');
      expect(feed.first.likeCount, 12);
      expect(feed.first.commentCount, 3);
      expect(feed.first.isLikedByCurrentUser, isTrue);
      expect(
        (await local.getFeedItems('other')).single.isLikedByCurrentUser,
        isFalse,
      );

      await local.saveFeedItems(me, []);
      expect(await local.getFeedItems(me.id), isEmpty);
      expect((await local.getFeedItems('other')).single.post.id, 'p2');
      expect(await local.getPostWithMedia('p1'), isNull);
      expect(
        await database.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
    },
  );

  test('refresh removes old media and latest liker', () async {
    await local.saveFeedItems(me, [item('p1')]);
    final old = item('p1');
    await local.saveFeedItems(me, [
      PostItem(
        post: old.post,
        author: old.author,
        media: [old.media.last],
        likeCount: 0,
        latestLiker: null,
        commentCount: 0,
        isLikedByCurrentUser: false,
      ),
    ]);
    final cached = (await local.getFeedItems(me.id)).single;
    expect(cached.media.length, 1);
    expect(cached.latestLiker, isNull);
    expect(cached.likeCount, 0);
  });

  test('invalid refresh rolls back without losing the previous feed', () async {
    await local.saveFeedItems(me, [item('old')]);
    // Repeated post IDs violate the account/post primary key.
    await expectLater(
      local.saveFeedItems(me, [item('new'), item('new')]),
      throwsA(isA<Exception>()),
    );
    expect((await local.getFeedItems(me.id)).single.post.id, 'old');
    expect(await local.getPostWithMedia('new'), isNull);
  });

  test('feed cache keeps at most 100 entries per account', () async {
    await local.saveFeedItems(
      me,
      List.generate(101, (index) => item('p$index')),
    );
    final cached = await local.getFeedItems(me.id);
    expect(cached.length, 100);
    expect(cached.last.post.id, 'p99');
    expect(await local.getPostWithMedia('p100'), isNull);
  });

  test(
    'partial post response does not erase feed counts or liked state',
    () async {
      final original = item('p1', liked: true);
      await local.saveFeedItems(me, [original]);
      await local.savePostWithMedia(
        PostWithMedia(
          post: PostModel(
            id: 'p1',
            userId: 'author',
            caption: 'Edited',
            createdAt: original.post.createdAt,
          ),
          media: original.media,
        ),
      );
      final cached = (await local.getFeedItems(me.id)).single;
      expect(cached.post.caption, 'Edited');
      expect(cached.likeCount, 12);
      expect(cached.commentCount, 3);
      expect(cached.latestLiker!.id, 'liker');
      expect(cached.isLikedByCurrentUser, isTrue);
    },
  );

  test('saved feed can be read separately from the fresh request', () async {
    await local.saveFeedItems(me, [item('old')]);
    remote.pendingFeed = Completer<List<PostItem>>();
    final cachedItems = await posts.getCachedFeedItems(me.id);
    expect(cachedItems.single.post.id, 'old');
    expect(remote.feedCalls, 0);

    final refresh = posts.getFeedItems(me.id);
    remote.pendingFeed!.complete([item('fresh')]);
    expect((await refresh).single.post.id, 'fresh');
    expect((await local.getFeedItems(me.id)).single.post.id, 'fresh');
  });

  testWidgets('home displays saved posts while fresh posts are still loading', (
    tester,
  ) async {
    final repository = DisplayedFeedRepository(local, [item('old')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          currentUser: me,
          onProfileTap: (_) {},
          postRepository: repository,
          storyRepository: EmptyStoryRepository(),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester
          .widget<PostListItem>(find.byType(PostListItem).first)
          .postItem
          .post
          .id,
      'old',
    );

    repository.refresh.complete([item('fresh')]);
    await tester.pump();
    expect(
      tester
          .widget<PostListItem>(find.byType(PostListItem).first)
          .postItem
          .post
          .id,
      'fresh',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home replaces a saved feed with a successful empty result', (
    tester,
  ) async {
    final repository = DisplayedFeedRepository(local, [item('old')]);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          currentUser: me,
          onProfileTap: (_) {},
          postRepository: repository,
          storyRepository: EmptyStoryRepository(),
        ),
      ),
    );
    await tester.pump();
    repository.refresh.complete([]);
    await tester.pump();
    expect(find.byType(PostListItem), findsNothing);
    expect(find.text('No posts available'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home can close before its refresh finishes', (tester) async {
    final repository = DisplayedFeedRepository(local, []);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          currentUser: me,
          onProfileTap: (_) {},
          postRepository: repository,
          storyRepository: EmptyStoryRepository(),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    repository.refresh.complete([item('fresh')]);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('offline feed and post details avoid remote requests', () async {
    await local.saveFeedItems(me, [item('saved')]);
    connection.connected = false;
    expect((await posts.getFeedItems(me.id)).single.post.id, 'saved');
    expect((await posts.getPostWithMedia('saved'))!.post.id, 'saved');
    expect(await posts.getFeedItems('another-account'), isEmpty);
    expect(remote.feedCalls, 0);
  });

  test(
    'network failure and timeout keep the cache; authorization errors propagate',
    () async {
      await local.saveFeedItems(me, [item('saved')]);
      for (final failure in [const NetworkFailure(), const TimeoutFailure()]) {
        remote.failure = failure;
        expect((await posts.getFeedItems(me.id)).single.post.id, 'saved');
      }
      remote.failure = const UnauthorizedFailure();
      await expectLater(
        posts.getFeedItems(me.id),
        throwsA(isA<UnauthorizedFailure>()),
      );
    },
  );

  test('network failure without a cache remains an error', () async {
    remote.failure = const NetworkFailure();
    await expectLater(
      posts.getFeedItems(me.id),
      throwsA(isA<NetworkFailure>()),
    );
  });

  test('successful empty feed replaces stale entries', () async {
    await local.saveFeedItems(me, [item('old')]);
    remote.feed = [];
    expect(await posts.getFeedItems(me.id), isEmpty);
    expect(await local.getFeedItems(me.id), isEmpty);
  });

  test(
    'first feed saves its account profile before foreign-key rows',
    () async {
      remote.feed = [item('new')];
      await posts.getFeedItems(me.id);
      expect((await local.getUser(me.id))!.id, me.id);
      expect((await local.getFeedItems(me.id)).single.post.id, 'new');
    },
  );

  test('cache write failure does not hide a successful remote feed', () async {
    final repository = PostRepository(
      remoteDataSource: remote,
      localDataSource: FailingCache(database),
      connectivityResult: connection,
    );
    remote.feed = [item('fresh')];
    expect((await repository.getFeedItems(me.id)).single.post.id, 'fresh');
  });

  test('user lookup and search use saved profiles offline', () async {
    await users.getUser(me.id);
    remote.searchResult = [user('sara')];
    await users.searchUsers('sara');
    connection.connected = false;
    expect((await users.getUser(me.id))!.id, me.id);
    expect((await users.searchUsers('SARA')).single.id, 'sara');
    expect(await users.getUser('missing'), isNull);
  });

  test('user timeout falls back, but successful deletion does not', () async {
    await local.saveUser(me);
    remote.failure = const TimeoutFailure();
    expect((await users.getUser(me.id))!.id, me.id);
    remote.failure = null;
    remote.userResult = null;
    expect(await users.getUser(me.id), isNull);
    expect(await local.getUser(me.id), isNull);
  });

  test('signup awaits server success before caching the profile', () async {
    remote.pendingAdd = Completer<void>();
    var completed = false;
    final adding = users.addUser(me).then((value) {
      completed = true;
      return value;
    });
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    expect(await local.getUser(me.id), isNull);
    remote.pendingAdd!.complete();
    expect(await adding, isTrue);
    expect((await local.getUser(me.id))!.id, me.id);
  });

  test(
    'own profile caches identity and counts without caching its grid',
    () async {
      final owner = UserModel(
        id: me.id,
        username: 'my_username',
        name: 'My Name',
        avatarUrl: 'https://example.com/avatar.jpg',
        bio: 'My bio',
        createdAt: me.createdAt,
      );
      remote.profileResult = profile(owner);
      final online = await users.getProfileData(me.id);
      expect(online!.isOffline, isFalse);

      // Saving a basic user or refreshing the feed must not reset these counts.
      await local.saveUser(owner);
      await local.saveFeedItems(owner, []);
      connection.connected = false;
      final cached = await users.getProfileData(me.id);
      expect(cached!.user.username, 'my_username');
      expect(cached.user.name, 'My Name');
      expect(cached.user.avatarUrl, owner.avatarUrl);
      expect(cached.user.bio, 'My bio');
      expect(cached.postCount, 12);
      expect(cached.followerCount, 34);
      expect(cached.followingCount, 56);
      expect(cached.posts, isEmpty);
      expect(cached.activeStories, isEmpty);
      expect(cached.isOffline, isTrue);
    },
  );

  test('feed author profile opens offline with zero counts', () async {
    await local.saveFeedItems(me, [item('p1')]);
    connection.connected = false;
    final cached = await users.getProfileData('author');
    expect(cached!.user.username, 'author');
    expect(cached.postCount, 0);
    expect(cached.followerCount, 0);
    expect(cached.followingCount, 0);
    expect(cached.posts, isEmpty);
    expect(cached.isOffline, isTrue);
  });

  test(
    'other profiles show zero offline even after visiting them online',
    () async {
      remote.profileResult = profile(user('author'));
      expect((await users.getProfileData('author'))!.followerCount, 34);
      connection.connected = false;
      final cached = await users.getProfileData('author');
      expect(cached!.postCount, 0);
      expect(cached.followerCount, 0);
      expect(cached.followingCount, 0);
    },
  );

  test(
    'profile timeout falls back and a successful retry restores live data',
    () async {
      await local.saveCurrentUserProfile(profile(me));
      remote.failure = const TimeoutFailure();
      expect((await users.getProfileData(me.id))!.isOffline, isTrue);
      remote.failure = null;
      remote.profileResult = profile(me, postCount: 20);
      final refreshed = await users.getProfileData(me.id);
      expect(refreshed!.isOffline, isFalse);
      expect(refreshed.postCount, 20);
      expect(refreshed.posts, isNotEmpty);
      connection.connected = false;
      expect((await users.getProfileData(me.id))!.postCount, 20);
    },
  );

  test(
    'uncached offline profile reports a connection error, not not-found',
    () async {
      connection.connected = false;
      await expectLater(
        users.getProfileData('unknown'),
        throwsA(isA<NetworkFailure>()),
      );
    },
  );

  testWidgets(
    'own offline profile shows saved counts and Retry; retry restores content',
    (tester) async {
      final repository = DisplayedProfileRepository(
        profile(me, offline: true),
        local,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            user: me,
            userRepository: repository,
            authRepository: FakeAuthRepository(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('12'), findsOneWidget);
      expect(find.text('34'), findsOneWidget);
      expect(find.text('56'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Profile not found.'), findsNothing);
      expect(find.text('No posts available'), findsNothing);

      repository.data = ProfileData(
        user: me,
        posts: const [],
        postCount: 0,
        followerCount: 34,
        followingCount: 56,
        isFollowedByCurrentUser: false,
        activeStories: const [],
      );
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Retry'), findsNothing);
      expect(find.text('No posts available'), findsOneWidget);
      expect(find.text('34'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'other offline profile shows username, three zero counts and Retry',
    (tester) async {
      final author = user('author');
      final data = ProfileData(
        user: author,
        posts: const [],
        postCount: 0,
        followerCount: 0,
        followingCount: 0,
        isFollowedByCurrentUser: false,
        activeStories: const [],
        isOffline: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ProfileScreen(
            user: author,
            userRepository: DisplayedProfileRepository(data, local),
            authRepository: FakeAuthRepository(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('author'), findsNWidgets(2));
      expect(find.text('0'), findsNWidgets(3));
      expect(find.text('Retry'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('clearing cache removes all four tables content', () async {
    await local.saveFeedItems(me, [item('p1')]);
    await local.clearCache();
    expect(await database.select(database.users).get(), isEmpty);
    expect(await database.select(database.posts).get(), isEmpty);
    expect(await database.select(database.postMedia).get(), isEmpty);
    expect(await database.select(database.feedItems).get(), isEmpty);
  });
}

UserModel user(String id) => UserModel(
  id: id,
  username: id,
  name: id,
  avatarUrl: null,
  bio: null,
  createdAt: DateTime.utc(2026, 12, 1),
);

PostItem item(String id, {bool liked = false}) => PostItem(
  post: PostModel(
    id: id,
    userId: 'author',
    caption: id,
    createdAt: DateTime.utc(2026, 12, 1),
  ),
  author: user('author'),
  media: [
    for (final position in [1, 0])
      PostMediaModel(
        id: '$id-$position',
        postId: id,
        mediaUrl: 'https://example.com/$id-$position.jpg',
        mediaType: 'image',
        position: position,
      ),
  ],
  likeCount: 12,
  latestLiker: user('liker'),
  commentCount: 3,
  isLikedByCurrentUser: liked,
);

class FakeConnection extends ConnectionAvailibility {
  bool connected = true;
  @override
  Future<bool> isConnected() async => connected;
}

class FakeRemoteDataSource extends RemoteDataSource {
  List<PostItem> feed = [];
  List<UserModel> searchResult = [];
  UserModel? userResult;
  ProfileData? profileResult;
  AppFailure? failure;
  Completer<List<PostItem>>? pendingFeed;
  Completer<void>? pendingAdd;
  int feedCalls = 0;

  @override
  Future<List<PostItem>> getFeedItems(String currentUserId) async {
    feedCalls++;
    if (failure != null) throw failure!;
    if (pendingFeed != null) return pendingFeed!.future;
    return feed;
  }

  @override
  Future<UserModel?> getUser(String userId) async {
    if (failure != null) throw failure!;
    return userResult;
  }

  @override
  Future<ProfileData?> getProfileData(
    String userId,
    String currentUserId,
  ) async {
    if (failure != null) throw failure!;
    return profileResult;
  }

  @override
  Future<List<UserModel>> searchUsers(String query) async {
    if (failure != null) throw failure!;
    return searchResult;
  }

  @override
  Future<void> addUser(UserModel user) async {
    if (pendingAdd != null) await pendingAdd!.future;
    if (failure != null) throw failure!;
  }
}

ProfileData profile(
  UserModel user, {
  int postCount = 12,
  bool offline = false,
}) {
  final post = item('profile-post');
  return ProfileData(
    user: user,
    posts: offline ? [] : [PostWithMedia(post: post.post, media: post.media)],
    postCount: postCount,
    followerCount: 34,
    followingCount: 56,
    isFollowedByCurrentUser: false,
    activeStories: const [],
    isOffline: offline,
  );
}

class FakeAuthRepository extends AuthRepository {
  @override
  Future<String?> getCurrentUserId() async => 'me';
}

class DisplayedProfileRepository extends UserRepository {
  ProfileData data;
  DisplayedProfileRepository(this.data, LocalDataSource localDataSource)
    : super(localDataSource: localDataSource);

  @override
  Future<ProfileData?> getProfileData(String userId) async => data;
}

class FailingCache extends LocalDataSource {
  FailingCache(super.database);

  @override
  Future<void> saveFeedItems(
    UserModel currentUser,
    List<PostItem> items,
  ) async {
    throw StateError('Simulated disk write failure');
  }
}

class DisplayedFeedRepository extends PostRepository {
  final List<PostItem> cachedItems;
  final refresh = Completer<List<PostItem>>();

  DisplayedFeedRepository(LocalDataSource localDataSource, this.cachedItems)
    : super(localDataSource: localDataSource);

  @override
  Future<List<PostItem>> getCachedFeedItems(String currentUserId) async =>
      cachedItems;

  @override
  Future<List<PostItem>> getFeedItems(String currentUserId) => refresh.future;
}

class EmptyStoryRepository extends StoryRepository {
  @override
  Future<List<StoryItemData>> getActiveStoryItems(String currentUserId) async =>
      [];
}
