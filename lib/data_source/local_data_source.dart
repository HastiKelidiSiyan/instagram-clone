import 'package:drift/drift.dart';
import 'package:instagram_clone/database/database.dart';
import 'package:instagram_clone/models/conversation_model.dart';
import 'package:instagram_clone/models/domain/direct_conversation_item.dart';
import 'package:instagram_clone/models/domain/post_item.dart';
import 'package:instagram_clone/models/domain/post_with_media.dart';
import 'package:instagram_clone/models/domain/profile_data.dart';
import 'package:instagram_clone/models/post_media_model.dart';
import 'package:instagram_clone/models/post_model.dart';
import 'package:instagram_clone/models/message_model.dart';
import 'package:instagram_clone/models/user_model.dart';

class LocalDataSource {
  final AppDatabase database;

  LocalDataSource([AppDatabase? database])
    : database = database ?? AppDatabase.instance;

  Future<void> saveUser(UserModel user) async {
    await database
        .into(database.users)
        .insertOnConflictUpdate(
          UsersCompanion.insert(
            id: user.id,
            username: user.username,
            name: user.name,
            avatarUrl: Value(user.avatarUrl),
            bio: Value(user.bio),
            createdAt: user.createdAt,
          ),
        );
  }

  Future<void> saveUsers(List<UserModel> users) async {
    await database.transaction(() async {
      for (final user in users) {
        await saveUser(user);
      }
    });
  }

  Future<UserModel?> getUser(String userId) async {
    final query = database.select(database.users);
    query.where((user) => user.id.equals(userId));
    final user = await query.getSingleOrNull();
    if (user == null) {
      return null;
    }
    return _userModel(user);
  }

  Future<List<UserModel>> searchUsers(String query) async {
    final searchText = query.toLowerCase();
    final searchQuery = database.select(database.users);
    // Drift uses | for OR between two database conditions.
    searchQuery.where(
      (user) =>
          user.username.lower().contains(searchText) |
          user.name.lower().contains(searchText),
    );
    searchQuery.orderBy([(user) => OrderingTerm.asc(user.username)]);
    searchQuery.limit(20);

    final users = await searchQuery.get();
    final results = <UserModel>[];
    for (final user in users) {
      results.add(_userModel(user));
    }
    return results;
  }

  Future<void> deleteUser(String userId) async {
    final query = database.delete(database.users);
    query.where((user) => user.id.equals(userId));
    await query.go();
  }

  Future<void> saveFeedItems(
    UserModel currentUser,
    List<PostItem> items,
  ) async {
    final cachedAt = DateTime.now();

    await database.transaction(() async {
      await saveUser(currentUser);
      final deleteFeed = database.delete(database.feedItems);
      deleteFeed.where((item) => item.currentUserId.equals(currentUser.id));
      await deleteFeed.go();

      // Keep the most recent 100 feed entries for this account.
      for (var index = 0; index < items.length && index < 100; index++) {
        final item = items[index];
        await saveUser(item.author);
        if (item.latestLiker != null) {
          await saveUser(item.latestLiker!);
        }

        await database
            .into(database.posts)
            .insertOnConflictUpdate(
              PostsCompanion.insert(
                id: item.post.id,
                userId: item.post.userId,
                caption: item.post.caption,
                createdAt: item.post.createdAt,
                likeCount: Value(item.likeCount),
                commentCount: Value(item.commentCount),
                latestLikerId: Value(item.latestLiker?.id),
                cachedAt: Value(cachedAt),
              ),
            );
        await _saveMedia(item.post.id, item.media);
        await database
            .into(database.feedItems)
            .insert(
              FeedItemsCompanion.insert(
                currentUserId: currentUser.id,
                postId: item.post.id,
                position: index,
                isLikedByCurrentUser: Value(item.isLikedByCurrentUser),
                cachedAt: Value(cachedAt),
              ),
            );
      }

      // Remove old posts that no longer belong to any account's cached feed.
      final feedItems = await database.select(database.feedItems).get();
      final postIds = <String>[];
      for (final item in feedItems) {
        postIds.add(item.postId);
      }
      final deleteOldPosts = database.delete(database.posts);
      deleteOldPosts.where((post) => post.id.isNotIn(postIds));
      await deleteOldPosts.go();
    });
  }

  Future<List<PostItem>> getFeedItems(String currentUserId) async {
    return database.transaction(() async {
      // 1. Read this account's feed entries in their saved order.
      final feedQuery = database.select(database.feedItems);
      feedQuery.where((item) => item.currentUserId.equals(currentUserId));
      feedQuery.orderBy([(item) => OrderingTerm.asc(item.position)]);
      final feedItems = await feedQuery.get();

      final postIds = <String>[];
      for (final item in feedItems) {
        postIds.add(item.postId);
      }

      // 2. Read the posts and remember each one by its ID.
      final postsQuery = database.select(database.posts);
      postsQuery.where((post) => post.id.isIn(postIds));
      final posts = await postsQuery.get();
      final postsById = <String, Post>{};
      final userIds = <String>[];
      for (final post in posts) {
        postsById[post.id] = post;
        userIds.add(post.userId);
        if (post.latestLikerId != null) {
          userIds.add(post.latestLikerId!);
        }
      }

      // 3. Read the authors, latest likers, and media for these posts.
      final usersQuery = database.select(database.users);
      usersQuery.where((user) => user.id.isIn(userIds));
      final users = await usersQuery.get();
      final usersById = <String, User>{};
      for (final user in users) {
        usersById[user.id] = user;
      }

      final mediaQuery = database.select(database.postMedia);
      mediaQuery.where((media) => media.postId.isIn(postIds));
      mediaQuery.orderBy([(media) => OrderingTerm.asc(media.position)]);
      final media = await mediaQuery.get();

      // 4. Put the saved information together for each feed item.
      final results = <PostItem>[];
      for (final feedItem in feedItems) {
        final post = postsById[feedItem.postId];
        if (post == null) {
          continue;
        }
        final author = usersById[post.userId];
        if (author == null) {
          continue;
        }

        UserModel? latestLiker;
        final savedLiker = usersById[post.latestLikerId];
        if (savedLiker != null) {
          latestLiker = _userModel(savedLiker);
        }

        final postMedia = <PostMediaModel>[];
        for (final item in media) {
          if (item.postId == post.id) {
            postMedia.add(_mediaModel(item));
          }
        }

        results.add(
          PostItem(
            post: _postModel(post),
            author: _userModel(author),
            media: postMedia,
            likeCount: post.likeCount,
            latestLiker: latestLiker,
            commentCount: post.commentCount,
            isLikedByCurrentUser: feedItem.isLikedByCurrentUser,
          ),
        );
      }
      return results;
    });
  }

  Future<void> savePostWithMedia(PostWithMedia item) async {
    await database.transaction(() async {
      // Only update fields supplied by this response, keeping cached counts.
      await database
          .into(database.posts)
          .insertOnConflictUpdate(
            PostsCompanion(
              id: Value(item.post.id),
              userId: Value(item.post.userId),
              caption: Value(item.post.caption),
              createdAt: Value(item.post.createdAt),
              cachedAt: Value(DateTime.now()),
            ),
          );
      await _saveMedia(item.post.id, item.media);
    });
  }

  Future<void> saveCurrentUserProfile(ProfileData profile) async {
    await database.transaction(() async {
      await saveUser(profile.user);
      final query = database.update(database.users);
      query.where((user) => user.id.equals(profile.user.id));
      await query.write(
        UsersCompanion(
          postCount: Value(profile.postCount),
          followerCount: Value(profile.followerCount),
          followingCount: Value(profile.followingCount),
        ),
      );
    });
  }

  Future<ProfileData?> getProfileData(
    String userId, {
    required bool isCurrentUser,
  }) async {
    final query = database.select(database.users);
    query.where((user) => user.id.equals(userId));
    final user = await query.getSingleOrNull();
    if (user == null) {
      return null;
    }

    var postCount = 0;
    var followerCount = 0;
    var followingCount = 0;
    if (isCurrentUser) {
      postCount = user.postCount;
      followerCount = user.followerCount;
      followingCount = user.followingCount;
    }

    return ProfileData(
      user: _userModel(user),
      posts: const [],
      postCount: postCount,
      followerCount: followerCount,
      followingCount: followingCount,
      isFollowedByCurrentUser: false,
      activeStories: const [],
      isOffline: true,
    );
  }

  Future<PostWithMedia?> getPostWithMedia(String postId) async {
    return database.transaction(() async {
      final postQuery = database.select(database.posts);
      postQuery.where((post) => post.id.equals(postId));
      final post = await postQuery.getSingleOrNull();
      if (post == null) {
        return null;
      }

      final mediaQuery = database.select(database.postMedia);
      mediaQuery.where((media) => media.postId.equals(postId));
      mediaQuery.orderBy([(media) => OrderingTerm.asc(media.position)]);
      final media = await mediaQuery.get();
      final postMedia = <PostMediaModel>[];
      for (final item in media) {
        postMedia.add(_mediaModel(item));
      }
      return PostWithMedia(
        post: _postModel(post),
        media: postMedia,
      );
    });
  }

  Future<void> _saveMedia(String postId, List<PostMediaModel> media) async {
    final query = database.delete(database.postMedia);
    query.where((item) => item.postId.equals(postId));
    await query.go();
    for (final item in media) {
      await database
          .into(database.postMedia)
          .insert(
            PostMediaCompanion.insert(
              id: item.id,
              postId: postId,
              mediaUrl: item.mediaUrl,
              mediaType: item.mediaType,
              position: item.position,
            ),
          );
    }
  }

  Future<void> saveDirectConversationItems(
    UserModel currentUser,
    List<DirectConversationItem> items,
  ) async {
    await database.transaction(() async {
      await saveUser(currentUser);
      final deleteItems = database.delete(database.directItems);
      deleteItems.where((item) => item.currentUserId.equals(currentUser.id));
      await deleteItems.go();

      final cachedAt = DateTime.now();
      for (var index = 0; index < items.length; index++) {
        final item = items[index];
        await saveUser(item.otherParticipant);
        final message = item.latestMessage;

        await database
            .into(database.directItems)
            .insert(
              DirectItemsCompanion.insert(
                currentUserId: currentUser.id,
                conversationId: item.conversation.id,
                conversationCreatedAt: item.conversation.createdAt,
                otherParticipantId: item.otherParticipant.id,
                latestMessageId: Value(message?.id),
                latestMessageSenderId: Value(message?.senderId),
                latestMessageText: Value(message?.text),
                latestMessageCreatedAt: Value(message?.createdAt),
                position: index,
                cachedAt: Value(cachedAt),
              ),
            );
      }
    });
  }

  Future<List<DirectConversationItem>> getDirectConversationItems(
    String currentUserId,
  ) async {
    return database.transaction(() async {
      final query = database.select(database.directItems);
      query.where((item) => item.currentUserId.equals(currentUserId));
      query.orderBy([(item) => OrderingTerm.asc(item.position)]);
      final savedItems = await query.get();

      final userIds = <String>[];
      for (final item in savedItems) {
        userIds.add(item.otherParticipantId);
      }
      final usersQuery = database.select(database.users);
      usersQuery.where((user) => user.id.isIn(userIds));
      final users = await usersQuery.get();
      final usersById = <String, User>{};
      for (final user in users) {
        usersById[user.id] = user;
      }

      final items = <DirectConversationItem>[];
      for (final savedItem in savedItems) {
        final user = usersById[savedItem.otherParticipantId];
        if (user == null) {
          continue;
        }

        MessageModel? latestMessage;
        if (savedItem.latestMessageId != null &&
            savedItem.latestMessageSenderId != null &&
            savedItem.latestMessageText != null &&
            savedItem.latestMessageCreatedAt != null) {
          latestMessage = MessageModel(
            id: savedItem.latestMessageId!,
            conversationId: savedItem.conversationId,
            senderId: savedItem.latestMessageSenderId!,
            text: savedItem.latestMessageText!,
            createdAt: savedItem.latestMessageCreatedAt!,
          );
        }

        items.add(
          DirectConversationItem(
            conversation: ConversationModel(
              id: savedItem.conversationId,
              createdAt: savedItem.conversationCreatedAt,
            ),
            otherParticipant: _userModel(user),
            latestMessage: latestMessage,
            activeStory: null,
          ),
        );
      }
      return items;
    });
  }

  Future<void> clearCache() async {
    await database.transaction(() async {
      await database.delete(database.directItems).go();
      await database.delete(database.feedItems).go();
      await database.delete(database.postMedia).go();
      await database.delete(database.posts).go();
      await database.delete(database.users).go();
    });
  }

  UserModel _userModel(User user) => UserModel(
    id: user.id,
    username: user.username,
    name: user.name,
    avatarUrl: user.avatarUrl,
    bio: user.bio,
    createdAt: user.createdAt,
  );

  PostModel _postModel(Post post) => PostModel(
    id: post.id,
    userId: post.userId,
    caption: post.caption,
    createdAt: post.createdAt,
  );

  PostMediaModel _mediaModel(PostMediaData media) => PostMediaModel(
    id: media.id,
    postId: media.postId,
    mediaUrl: media.mediaUrl,
    mediaType: media.mediaType,
    position: media.position,
  );
}
