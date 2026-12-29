import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/emby/emby_library.dart';
import '../models/emby/emby_media_item.dart';
import '../models/home_browse.dart';
import 'emby_provider.dart';
import 'settings_provider.dart';

/// Order view roots so the active [section] hits the right collection first.
List<String> orderedSeedIdsForHomeSection(List<EmbyLibrary> libs, List<String> seedIds, String section) {
  final byId = {for (final l in libs) l.id: l};
  int rank(String id) {
    final l = byId[id];
    final c = l?.collectionType?.toLowerCase() ?? '';
    if (section == 'movie') {
      if (c == 'movies') return 0;
      if (c == 'mixed') return 1;
      if (c == 'tvshows') return 2;
    } else if (section == 'series') {
      if (c == 'tvshows') return 0;
      if (c == 'mixed') return 1;
      if (c == 'movies') return 2;
    }
    return 3;
  }

  final ids = [...seedIds];
  ids.sort((a, b) => rank(a).compareTo(rank(b)));
  return ids;
}

@immutable
class HomeHubSectionListState {
  const HomeHubSectionListState({
    this.items = const [],
    this.hasMore = true,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
  });

  final List<EmbyMediaItem> items;
  final bool hasMore;
  final bool isLoading;
  final bool isLoadingMore;
  final Object? error;

  HomeHubSectionListState copyWith({
    List<EmbyMediaItem>? items,
    bool? hasMore,
    bool? isLoading,
    bool? isLoadingMore,
    Object? error = _sentinel,
  }) {
    return HomeHubSectionListState(
      items: items ?? this.items,
      hasMore: hasMore ?? this.hasMore,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: identical(error, _sentinel) ? this.error : error,
    );
  }

  static const _sentinel = Object();
}

class HomeHubSectionListNotifier extends Notifier<HomeHubSectionListState> {
  HomeHubSectionListNotifier(this.section);

  static const _pageSize = 48;
  static const _prefetchMinItems = 36;
  static const _prefetchMaxExtraPages = 4;

  final String section;
  final Set<String> _seen = {};
  List<String> _orderedSeeds = [];
  int _libIndex = 0;
  int _startIndex = 0;
  int _generation = 0;
  bool _prefetching = false;

  @override
  HomeHubSectionListState build() {
    Future.microtask(() {
      if (ref.mounted) refresh();
    });
    return const HomeHubSectionListState(isLoading: true);
  }

  Future<void> refresh() async {
    final gen = ++_generation;
    _prefetching = false;
    _seen.clear();
    _libIndex = 0;
    _startIndex = 0;
    _orderedSeeds = [];
    state = const HomeHubSectionListState(isLoading: true);
    if (section == 'recent') {
      await _loadRecent(gen);
      return;
    }
    await _loadNextBatch(append: false, generation: gen);
    if (!ref.mounted || gen != _generation) return;
    await _prefetchIfSparse(gen);
  }

  Future<void> loadMore() async {
    if (section == 'recent') return;
    if (_prefetching || state.isLoading || state.isLoadingMore || !state.hasMore) {
      return;
    }
    final gen = _generation;
    state = state.copyWith(isLoadingMore: true, error: null);
    await _loadNextBatch(append: true, generation: gen);
  }

  Future<void> _loadRecent(int gen) async {
    try {
      final list = await ref.read(embyResumeProvider.future);
      if (!ref.mounted || gen != _generation) return;
      state = HomeHubSectionListState(items: list, hasMore: false, isLoading: false);
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      state = HomeHubSectionListState(isLoading: false, error: e);
    }
  }

  Future<void> _prefetchIfSparse(int gen) async {
    if (state.error != null || !state.hasMore) return;
    _prefetching = true;
    try {
      var extra = 0;
      while (ref.mounted &&
          gen == _generation &&
          state.hasMore &&
          state.items.length < _prefetchMinItems &&
          extra < _prefetchMaxExtraPages) {
        extra++;
        state = state.copyWith(isLoadingMore: true, error: null);
        await _loadNextBatch(append: true, generation: gen);
        if (!ref.mounted || gen != _generation || state.error != null) break;
      }
    } finally {
      if (gen == _generation) _prefetching = false;
    }
  }

  Future<void> _loadNextBatch({
    required bool append,
    required int generation,
  }) async {
    try {
      if (_orderedSeeds.isEmpty) {
        final libs = await ref.read(embyLibrariesProvider.future);
        if (!ref.mounted || generation != _generation) return;
        final seeds = seedParentIdsFromLibraries(libs);
        if (seeds.isEmpty) {
          state = HomeHubSectionListState(
            items: append ? state.items : const [],
            hasMore: false,
            isLoading: false,
            isLoadingMore: false,
          );
          return;
        }
        _orderedSeeds = orderedSeedIdsForHomeSection(libs, seeds, section);
      }

      final include = section == 'movie' ? 'Movie' : 'Series';
      final wantMovie = section == 'movie';
      final api = ref.read(embyServiceProvider);
      final batch = <EmbyMediaItem>[];

      while (batch.length < _pageSize && _libIndex < _orderedSeeds.length) {
        final pid = _orderedSeeds[_libIndex];
        final raw = await api.getItems(
          parentId: pid,
          startIndex: _startIndex,
          limit: _pageSize,
          includeItemTypes: include,
          recursive: true,
          sortBy: 'SortName',
          sortOrder: 'Ascending',
        );
        if (!ref.mounted || generation != _generation) return;

        if (raw.isEmpty) {
          _libIndex++;
          _startIndex = 0;
          continue;
        }

        for (final m in raw) {
          final okType = wantMovie ? m.type == 'Movie' : m.type == 'Series';
          if (!okType) continue;
          if (_seen.add(m.id)) batch.add(m);
        }

        _startIndex += raw.length;
        if (raw.length < _pageSize) {
          _libIndex++;
          _startIndex = 0;
        }
      }

      final merged = append ? [...state.items, ...batch] : batch;
      final hasMore = _libIndex < _orderedSeeds.length;
      state = HomeHubSectionListState(
        items: merged,
        hasMore: hasMore,
        isLoading: false,
        isLoadingMore: false,
      );
    } catch (e) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        isLoading: false,
        isLoadingMore: false,
        error: e,
      );
    }
  }
}

final homeHubSectionProvider = NotifierProvider.autoDispose
    .family<HomeHubSectionListNotifier, HomeHubSectionListState, String>(
  HomeHubSectionListNotifier.new,
);
