import 'package:flutter/foundation.dart';
import 'package:instagram_clone/data_source/local_data_source.dart';
import 'package:instagram_clone/data_source/remote_data_source.dart';
import 'package:instagram_clone/models/app_failure.dart';
import 'package:instagram_clone/models/domain/direct_conversation_item.dart';
import 'package:instagram_clone/models/domain/message_with_sender.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/services/connection_availability.dart';

class ConversationRepository {
  final RemoteDataSource remoteDataSource;
  final LocalDataSource localDataSource;
  final ConnectionAvailibility connectivityResult;

  ConversationRepository({
    RemoteDataSource? remoteDataSource,
    LocalDataSource? localDataSource,
    ConnectionAvailibility? connectivityResult,
  }) : remoteDataSource = remoteDataSource ?? RemoteDataSource(),
       localDataSource = localDataSource ?? LocalDataSource(),
       connectivityResult = connectivityResult ?? ConnectionAvailibility();

  Future<List<DirectConversationItem>> getDirectConversationItems(
    String currentUserId,
  ) async {
    if (!await connectivityResult.isConnected()) {
      return getCachedDirectConversationItems(currentUserId);
    }

    List<DirectConversationItem> items;
    try {
      items = await remoteDataSource.getDirectConversationItems(
        currentUserId,
      );
    } on NetworkFailure {
      final cachedItems = await getCachedDirectConversationItems(currentUserId);
      if (cachedItems.isEmpty) {
        rethrow;
      }
      return cachedItems;
    } on TimeoutFailure {
      final cachedItems = await getCachedDirectConversationItems(currentUserId);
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
        await localDataSource.saveDirectConversationItems(currentUser, items);
      }
    } catch (error) {
      debugPrint('Could not cache directs: $error');
    }
    return items;
  }

  Future<List<DirectConversationItem>> getCachedDirectConversationItems(
    String currentUserId,
  ) async {
    try {
      return await localDataSource.getDirectConversationItems(currentUserId);
    } catch (error) {
      debugPrint('Could not read cached directs: $error');
      return [];
    }
  }

  Future<List<MessageWithSender>> getConversationMessages(
    String conversationId,
  ) async {
    if (await connectivityResult.isConnected()) {
      return remoteDataSource.getConversationMessages(
        conversationId,
      );
    }

    return [];
  }
}
