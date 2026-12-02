import 'package:flutter/foundation.dart';
import 'package:instagram_clone/data_source/local_data_source.dart';
import 'package:instagram_clone/data_source/remote_data_source.dart';
import 'package:instagram_clone/models/app_failure.dart';
import 'package:instagram_clone/models/domain/profile_data.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/repositories/auth_repository.dart';
import 'package:instagram_clone/services/connection_availability.dart';

class UserRepository {
  final RemoteDataSource remoteDataSource;
  final LocalDataSource localDataSource;
  final ConnectionAvailibility connectivityResult;
  final AuthRepository authRepository;

  UserRepository({
    RemoteDataSource? remoteDataSource,
    LocalDataSource? localDataSource,
    ConnectionAvailibility? connectivityResult,
    AuthRepository? authRepository,
  }) : remoteDataSource = remoteDataSource ?? RemoteDataSource(),
       localDataSource = localDataSource ?? LocalDataSource(),
       connectivityResult = connectivityResult ?? ConnectionAvailibility(),
       authRepository = authRepository ?? AuthRepository();

  Future<List<UserModel>> searchUsers(String query) async {
    if (!await connectivityResult.isConnected()) {
      return _cachedSearch(query);
    }

    List<UserModel> users;
    try {
      users = await remoteDataSource.searchUsers(query);
    } on NetworkFailure {
      final cachedUsers = await _cachedSearch(query);
      if (cachedUsers.isEmpty) {
        rethrow;
      }
      return cachedUsers;
    } on TimeoutFailure {
      final cachedUsers = await _cachedSearch(query);
      if (cachedUsers.isEmpty) {
        rethrow;
      }
      return cachedUsers;
    }
    await _cacheUsers(users);
    return users;
  }

  Future<UserModel?> getUser(String userId) async {
    if (!await connectivityResult.isConnected()) {
      return _cachedUser(userId);
    }

    UserModel? user;
    try {
      user = await remoteDataSource.getUser(userId);
    } on NetworkFailure {
      final cachedUser = await _cachedUser(userId);
      if (cachedUser == null) {
        rethrow;
      }
      return cachedUser;
    } on TimeoutFailure {
      final cachedUser = await _cachedUser(userId);
      if (cachedUser == null) {
        rethrow;
      }
      return cachedUser;
    }
    if (user != null) {
      await _cacheUsers([user]);
    } else {
      try {
        await localDataSource.deleteUser(userId);
      } catch (error) {
        debugPrint('Could not remove cached user: $error');
      }
    }
    return user;
  }

  Future<ProfileData?> getProfileData(String userId) async {
    final currentUserId = await authRepository.getCurrentUserId();
    if (currentUserId == null) {
      throw const UnauthorizedFailure();
    }

    final isCurrentUser = userId == currentUserId;
    if (!await connectivityResult.isConnected()) {
      final cachedProfile = await _cachedProfile(userId, isCurrentUser);
      if (cachedProfile == null) {
        throw const NetworkFailure();
      }
      return cachedProfile;
    }

    ProfileData? profile;
    try {
      profile = await remoteDataSource.getProfileData(
        userId,
        currentUserId,
      );
    } on NetworkFailure {
      final cachedProfile = await _cachedProfile(userId, isCurrentUser);
      if (cachedProfile == null) {
        rethrow;
      }
      return cachedProfile;
    } on TimeoutFailure {
      final cachedProfile = await _cachedProfile(userId, isCurrentUser);
      if (cachedProfile == null) {
        rethrow;
      }
      return cachedProfile;
    }

    if (profile != null) {
      try {
        if (isCurrentUser) {
          await localDataSource.saveCurrentUserProfile(profile);
        } else {
          await localDataSource.saveUser(profile.user);
        }
      } catch (error) {
        debugPrint('Could not cache profile details: $error');
      }
    }
    return profile;
  }

  Future<bool> addUser(UserModel user) async {
    if (await connectivityResult.isConnected()) {
      await remoteDataSource.addUser(user);
      await _cacheUsers([user]);
      return true;
    }

    return false;
  }

  Future<void> _cacheUsers(List<UserModel> users) async {
    try {
      await localDataSource.saveUsers(users);
    } catch (error) {
      debugPrint('Could not cache users: $error');
    }
  }

  Future<UserModel?> _cachedUser(String userId) async {
    try {
      return await localDataSource.getUser(userId);
    } catch (error) {
      debugPrint('Could not read cached user: $error');
      return null;
    }
  }

  Future<List<UserModel>> _cachedSearch(String query) async {
    try {
      return await localDataSource.searchUsers(query);
    } catch (error) {
      debugPrint('Could not search cached users: $error');
      return [];
    }
  }

  Future<ProfileData?> _cachedProfile(String userId, bool isCurrentUser) async {
    try {
      return await localDataSource.getProfileData(
        userId,
        isCurrentUser: isCurrentUser,
      );
    } catch (error) {
      debugPrint('Could not read cached profile: $error');
      return null;
    }
  }
}
