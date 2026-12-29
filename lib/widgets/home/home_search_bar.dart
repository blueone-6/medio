import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../search/media_search_field.dart';
import 'home_layout.dart';

/// Home search entry; scrolls with feed (not pinned over content).
class HomeSearchBar extends StatelessWidget {
  const HomeSearchBar({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          HomeLayout.horizontalMargin,
          HomeLayout.searchBarVerticalMargin,
          HomeLayout.horizontalMargin,
          HomeLayout.searchBarVerticalMargin,
        ),
        child: MediaSearchEntry(
          hintText: '搜索电影、剧集',
          onTap: () => context.push('/search'),
        ),
      ),
    );
  }
}
