import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:instagram_clone/models/domain/direct_conversation_item.dart';
import 'package:instagram_clone/models/user_model.dart';
import 'package:instagram_clone/repositories/conversation_repository.dart';
import 'package:instagram_clone/ui/app_icon.dart';
import 'package:instagram_clone/widgets/direct_list_item.dart';

class DirectsScreen extends StatefulWidget {
  const DirectsScreen({
    super.key,
    required this.currentUser,
    this.conversationRepository,
  });

  final UserModel currentUser;
  final ConversationRepository? conversationRepository;

  @override
  State<DirectsScreen> createState() => _DirectsScreenState();
}

class _DirectsScreenState extends State<DirectsScreen> {
  List<DirectConversationItem> conversations = [];
  bool isLoading = true;
  bool hasError = false;
  late final ConversationRepository conversationRepository;

  @override
  void initState() {
    super.initState();
    conversationRepository =
        widget.conversationRepository ?? ConversationRepository();
    _loadDirects();
  }

  Future<void> _loadDirects() async {
    final cachedItems = await conversationRepository
        .getCachedDirectConversationItems(
          widget.currentUser.id,
        );
    if (!mounted) return;

    if (cachedItems.isNotEmpty) {
      setState(() {
        conversations = cachedItems;
        isLoading = false;
      });
    }
    await _refreshDirects();
  }

  Future<void> _refreshDirects() async {
    setState(() {
      hasError = false;
      isLoading = conversations.isEmpty;
    });
    try {
      final items = await conversationRepository.getDirectConversationItems(
        widget.currentUser.id,
      );
      if (!mounted) return;

      setState(() {
        conversations = items;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;

      debugPrint('DIRECTS ERROR: $error');
      setState(() {
        hasError = true;
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Scaffold(
        appBar: _directsAppBar(widget.currentUser),
        body: _directsList(conversations, isLoading, hasError, _refreshDirects),
        bottomNavigationBar: _footer(),
      ),
    );
  }
}

PreferredSizeWidget _directsAppBar(UserModel me) {
  return AppBar(
    toolbarHeight: 44,
    titleSpacing: 0,
    leadingWidth: 0,
    automaticallyImplyLeading: false,
    title: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(width: 15),
        InkWell(
          onTap: () {
            Get.back();
          },
          child: AppIcon(
            asset: "assets/images/backIcon.png",
            height: 17,
            width: 9,
          ),
        ),
        Spacer(),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            me.username,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        Spacer(),
        AppIcon(asset: "assets/images/AddIcon.png", height: 19, width: 19),
        SizedBox(width: 18),
      ],
    ),
  );
}

Widget _directsList(
  List<DirectConversationItem> conversations,
  bool isLoading,
  bool hasError,
  Future<void> Function() refresh,
) {
  Widget content;
  if (isLoading) {
    content = const Center(child: CircularProgressIndicator());
  } else if (hasError) {
    content = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Could not load conversations'),
          TextButton.icon(
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  } else if (conversations.isEmpty) {
    content = const Center(
      child: Text(
        'No conversations yet',
        style: TextStyle(fontSize: 13, color: Colors.grey),
      ),
    );
  } else {
    content = ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: conversations.length,
      itemBuilder: (context, index) {
        final item = conversations[index];
        return DirectListItem(
          item: item,
          onTap: () {
            debugPrint('Open conversation: ${item.conversation.id}');
          },
        );
      },
    );
  }
  return RefreshIndicator(onRefresh: refresh, child: content);
}

Widget _footer() {
  return SizedBox(
    height: 45,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Image.asset(
          "assets/images/BlueCameraIcon.png",
          height: 19,
          width: 20,
        ),
        SizedBox(width: 8),
        Text(
          "Camera",
          style: TextStyle(fontSize: 13, color: Color(0xffa3897f)),
        ),
      ],
    ),
  );
}
