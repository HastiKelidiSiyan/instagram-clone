import 'package:flutter/foundation.dart';
import 'package:instagram_clone/data_source/local_data_source.dart';
import 'package:instagram_clone/data_source/remote_data_source.dart';
import 'package:instagram_clone/models/app_failure.dart';
import 'package:instagram_clone/models/domain/post_with_media.dart';
import 'package:instagram_clone/models/domain/post_item.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/services/connection_availability.dart';

class PostRepository {
  final RemoteDataSource remoteDataSource;
  final LocalDataSource localDataSource;
  final ConnectionAvailibility connectivityResult;

  PostRepository({
    RemoteDataSource? remoteDataSource,
    LocalDataSource? localDataSource,
    ConnectionAvailibility? connectivityResult,
  }) : remoteDataSource = remoteDataSource ?? RemoteDataSource(),
       localDataSource = localDataSource ?? LocalDataSource(),
       connectivityResult = connectivityResult ?? ConnectionAvailibility();

  Future<List<PostItem>> getFeedItems(String currentUserId) async {
    if (!await connectivityResult.isConnected()) {
      return getCachedFeedItems(currentUserId);
    }

    List<PostItem> items;
    try {
      items = await remoteDataSource.getFeedItems(currentUserId);
    } on NetworkFailure {
      final cachedItems = await getCachedFeedItems(currentUserId);
      if (cachedItems.isEmpty) {
        rethrow;
      }
      return cachedItems;
    } on TimeoutFailure {
      final cachedItems = await getCachedFeedItems(currentUserId);
      if (cachedItems.isEmpty) {
        rethrow;
      }
      return cachedItems;
    }

    try {
      final cachedUser = await localDataSource.getUser(currentUserId);
      UserModel? currentUser;
      if (cachedUser != null) {
        currentUser = cachedUser;
      } else {
        currentUser = await remoteDataSource.getUser(currentUserId);
      }
      if (currentUser != null) {
        await localDataSource.saveFeedItems(currentUser, items);
      }
    } catch (error) {
      debugPrint('Could not cache feed: $error');
    }
    return items;
  }

  Future<PostWithMedia?> getPostWithMedia(String postId) async {
    if (!await connectivityResult.isConnected()) {
      return _cachedPost(postId);
    }

    PostWithMedia item;
    try {
      item = await remoteDataSource.getPostWithMedia(postId);
    } on NetworkFailure {
      final cachedPost = await _cachedPost(postId);
      if (cachedPost == null) {
        rethrow;
      }
      return cachedPost;
    } on TimeoutFailure {
      final cachedPost = await _cachedPost(postId);
      if (cachedPost == null) {
        rethrow;
      }
      return cachedPost;
    }

    try {
      final cachedAuthor = await localDataSource.getUser(item.post.userId);
      UserModel? author;
      if (cachedAuthor != null) {
        author = cachedAuthor;
      } else {
        author = await remoteDataSource.getUser(item.post.userId);
      }
      if (author != null) {
        await localDataSource.saveUser(author);
        await localDataSource.savePostWithMedia(item);
      }
    } catch (error) {
      debugPrint('Could not cache post: $error');
    }
    return item;
  }

  Future<List<PostItem>> getCachedFeedItems(String currentUserId) async {
    try {
      return await localDataSource.getFeedItems(currentUserId);
    } catch (error) {
      debugPrint('Could not read cached feed: $error');
      return [];
    }
  }

  Future<PostWithMedia?> _cachedPost(String postId) async {
    try {
      return await localDataSource.getPostWithMedia(postId);
    } catch (error) {
      debugPrint('Could not read cached post: $error');
      return null;
    }
  }
}
