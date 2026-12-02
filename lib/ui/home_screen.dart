import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:instagram_clone/models/domain/post_item.dart';
import 'package:instagram_clone/models/domain/story_item_data.dart';
import 'package:instagram_clone/ui/app_icon.dart';
import 'package:instagram_clone/ui/app_feedback.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/ui/directs_screen.dart';
import 'package:instagram_clone/models/app_failure.dart';
import 'package:instagram_clone/widgets/story_item.dart';
import 'package:instagram_clone/widgets/post_list_item.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:instagram_clone/repositories/post_repository.dart';
import 'package:instagram_clone/repositories/story_repository.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.currentUser,
    required this.onProfileTap,
    this.postRepository,
    this.storyRepository,
  });

  final UserModel currentUser;
  final Function(String) onProfileTap;
  final PostRepository? postRepository;
  final StoryRepository? storyRepository;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<PostItem> feedItems = [];
  bool isLoadingFeed = true;
  bool hasFeedError = false;
  late final PostRepository postRepository;
  late final StoryRepository storyRepository;
  late Future<List<StoryItemData>> storyItems;

  @override
  void initState() {
    super.initState();
    postRepository = widget.postRepository ?? PostRepository();
    storyRepository = widget.storyRepository ?? StoryRepository();
    storyItems = storyRepository.getActiveStoryItems(widget.currentUser.id);
    _loadFeed();
  }

  Future<void> _loadFeed() async {
    final cachedItems = await postRepository.getCachedFeedItems(
      widget.currentUser.id,
    );
    if (!mounted) return;

    if (cachedItems.isNotEmpty) {
      setState(() {
        feedItems = cachedItems;
        isLoadingFeed = false;
      });
    }

    await _refreshFeed();
  }

  Future<void> _refreshFeed() async {
    setState(() {
      hasFeedError = false;
      isLoadingFeed = feedItems.isEmpty;
    });

    try {
      final freshItems = await postRepository.getFeedItems(
        widget.currentUser.id,
      );
      if (!mounted) return;

      setState(() {
        feedItems = freshItems;
        isLoadingFeed = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        hasFeedError = true;
        isLoadingFeed = false;
      });
      if (error is AppFailure) {
        AppFeedback.showFailure(context, error);
      } else {
        AppFeedback.showException(context, error.toString());
      }
    }
  }

  Future<void> _refreshStories() async {
    setState(() {
      storyItems = storyRepository.getActiveStoryItems(widget.currentUser.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _homeAppBar(widget.currentUser),
      body: _homeBody(
        widget.currentUser,
        widget.onProfileTap,
        storyItems,
        _refreshFeed,
        _refreshStories,
      ),
    );
  }

  PreferredSizeWidget _homeAppBar(UserModel me) {
    return AppBar(
      toolbarHeight: 44,
      titleSpacing: 0,
      leadingWidth: 0,
      title: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 5.0),
        child: Row(
          children: [
            AppIcon(
              asset: "assets/images/InstagramLogo.png",
              height: 36,
              width: 100,
            ),
            Spacer(),
            Row(
              children: [
                AppIcon(
                  asset: "assets/images/AddIcon.png",
                  height: 17,
                  width: 17,
                ),
                SizedBox(width: 16),
                AppIcon(
                  asset: "assets/images/HeartIcon.png",
                  height: 17,
                  width: 17,
                ),
                SizedBox(width: 16),
                InkWell(
                  child: AppIcon(
                    asset: "assets/images/DirectIcon.png",
                    height: 17,
                    width: 17,
                  ),
                  onTap: () {
                    Get.to(() => DirectsScreen(currentUser: me));
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _homeBody(
    UserModel me,
    Function(String) onProfileTap,
    Future<List<StoryItemData>>? storiesFuture,
    Future<void> Function() refreshPosts,
    Future<void> Function() refreshStories,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _storiesSection(me, onProfileTap, storiesFuture, refreshStories),
        Container(height: 1, color: Color(0xffcecece)),
        Expanded(
          child: _postsSection(onProfileTap, refreshPosts),
        ),
      ],
    );
  }

  Widget _postsSection(
    Function(String) onProfileTap,
    Future<void> Function() refreshPosts,
  ) {
    Widget content;

    if (hasFeedError) {
      content = Center(
        child: IconButton(
          onPressed: refreshPosts,
          icon: Icon(Icons.refresh),
        ),
      );
    } else if (isLoadingFeed) {
      content = Center(child: CircularProgressIndicator());
    } else if (feedItems.isEmpty) {
      content = const Center(child: Text('No posts available'));
    } else {
      content = ListView.separated(
        itemBuilder: (context, index) {
          return PostListItem(
            postItem: feedItems[index],
            onProfileTap: onProfileTap,
          );
        },
        separatorBuilder: (context, index) {
          return SizedBox(height: 0, width: 0);
        },
        itemCount: feedItems.length,
      );
    }

    return RefreshIndicator(
      onRefresh: refreshPosts,
      child: content,
    );
  }

  Widget _storiesSection(
    UserModel currentUser,
    Function(String) onProfileTap,
    Future<List<StoryItemData>>? storiesFuture,
    Future<void> Function() refreshStories,
  ) {
    return SizedBox(
      height: 97,
      child: RefreshIndicator(
        onRefresh: refreshStories,
        child: FutureBuilder(
          future: storiesFuture,
          builder: (context, snapshot) {
            if (snapshot.hasData) {
              if (snapshot.data!.isEmpty) {
                return const Center(child: Text('No stories available'));
              }

              return ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: snapshot.data!.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return HomeProfile(
                      imageUrl: currentUser.avatarUrl,
                      label: "Your Story",
                    );
                  } else {
                    final item = snapshot.data![index - 1];
                    return StoryItem(
                      storyItem: item,
                      onTap: () {},
                      radius: 25,
                      isDirect: false,
                    );
                  }
                },
              );
            } else if (snapshot.hasError) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (snapshot.error is AppFailure) {
                  AppFeedback.showFailure(
                    context,
                    snapshot.error as AppFailure,
                  );
                } else {
                  AppFeedback.showException(context, snapshot.error.toString());
                }
              });
              return Center(
                child: IconButton(
                  onPressed: refreshStories,
                  icon: Icon(Icons.refresh),
                ),
              );
            } else {
              return Center(child: CircularProgressIndicator());
            }
          },
        ),
      ),
    );
  }
}

class HomeProfile extends StatelessWidget {
  final String? imageUrl;
  final String label;

  const HomeProfile({super.key, required this.imageUrl, required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Stack(
            alignment: AlignmentGeometry.center,
            children: [
              SizedBox(width: 58, height: 58),
              Container(
                height: 54,
                width: 54,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(context).colorScheme.surface,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(3.0),
                child: CircleAvatar(
                  radius: 25,
                  child: ClipOval(
                    child: CachedNetworkImage(
                      imageUrl: imageUrl ?? '',
                      placeholder: (context, url) =>
                          Center(child: CircularProgressIndicator()),
                      errorWidget: (context, url, error) =>
                          Center(child: Icon(Icons.error)),
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 8),
          Text(label, style: TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}
