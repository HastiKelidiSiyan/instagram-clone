import 'package:instagram_clone/data_source/remote_data_source.dart';
import 'package:instagram_clone/models/domain/post_with_media.dart';
import 'package:instagram_clone/models/domain/post_item.dart';
import 'package:instagram_clone/services/connection_availability.dart';

class PostRepository {
  final RemoteDataSource remoteDataSource = RemoteDataSource();
  // final LocalDataSource localDataSource = LocalDataSource();
  final ConnectionAvailibility connectivityResult = ConnectionAvailibility();

  Future<List<PostItem>> getFeedItems(String currentUserId) async {
    if (await connectivityResult.isConnected()) {
      return remoteDataSource.getFeedItems(currentUserId);
    }

    return [];
  }

  Future<PostWithMedia?> getPostWithMedia(String postId) async {
        if (await connectivityResult.isConnected()) {
      return remoteDataSource.getPostWithMedia(postId);
    }

    return null;
  }

}
