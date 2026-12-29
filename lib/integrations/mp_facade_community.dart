import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/player/external_cdn_headers.dart';
import '../services/emby_service.dart';
import '../services/settings_service.dart';
import 'mp_facade.dart';

/// Community build: no MoviePilot calls, no docker hostname rewrites, no
/// Discover/Subscription routes. It still injects 115 CDN playback headers for
/// common Emby/Jellyfin 302/307 strm setups that redirect directly to 115 CDN.
final class CommunityMpFacade implements MpFacade {
  const CommunityMpFacade();

  @override
  bool get moviePilotEnabled => false;

  @override
  String get appSubtitle => 'Emby';

  @override
  bool isExternalCdnUrl(String url) => isExternalCdnPlaybackUrl(url);

  @override
  bool isStrmRedirectPath(String embyPath) => false;

  @override
  Map<String, String>? extraPlaybackHeaders(String url) {
    if (isExternalCdnPlaybackUrl(url)) {
      return externalCdnPlaybackHttpHeadersForUrl(url);
    }
    return null;
  }

  @override
  Map<String, String>? strmRedirectPlaybackHeaders() =>
      externalCdnPlaybackHttpHeaders();

  @override
  Future<String?> resolveStrmCdnOpenUrl({
    required String embyStreamUrl,
    Future<String>? cdnUrlFuture,
    required EmbyService emby,
    required SettingsService settings,
    required bool Function() isCancelled,
    String logTag = 'Player',
  }) async {
    return null;
  }

  @override
  Future<bool> clearStrmRedirectCache(SettingsService settings) async => false;

  @override
  Future<String>? prefetchStrmCdnUrl({
    required String embyStreamUrl,
    required EmbyService emby,
  }) {
    return null;
  }

  @override
  Future<MpLoginResult> loginMoviePilot({
    required SettingsService settings,
    required String baseUrl,
    required String username,
    required String password,
    String? otpPassword,
    bool rememberPassword = true,
  }) async {
    return const MpLoginResult(error: '当前版本未启用 MoviePilot');
  }

  @override
  String rewriteDockerHost(String url, SettingsService settings) => url;

  @override
  List<RouteBase> buildExtraRoutes() => const [];

  @override
  List<MpSidebarEntry> buildExtraSidebarEntries() => const [];

  @override
  Widget? buildServerConfigCard(BuildContext context) => null;

  @override
  Widget? buildTvServerConfigView(
    BuildContext context, {
    required VoidCallback onSwitchToEmbyDirect,
  }) =>
      null;

  @override
  Widget? buildDiscoverPane({
    double? maxContentWidth,
    ValueNotifier<bool>? searchExpanded,
  }) =>
      null;

  @override
  Widget? buildSubscriptionsPane({double? maxContentWidth}) => null;

  @override
  Widget? buildNotificationsPane({double? maxContentWidth}) => null;

  @override
  Widget? buildNotificationBadge() => null;

  @override
  Widget? buildNotificationButton(BuildContext context) => null;

  @override
  Widget? buildLibrarySubscribeCta(BuildContext context) => null;

  @override
  Widget? buildServerStatusSettingsTile(BuildContext context) => null;

  @override
  Widget? buildTvServerStatusSettingsTile(
    BuildContext context, {
    required double traversalOrder,
  }) =>
      null;

  @override
  Widget? buildTvDiscoverPane() => null;

  @override
  Widget? buildTvSubscriptionsPane() => null;

  @override
  bool canAccessDiscover(SettingsService settings) => false;

  @override
  bool canAccessSubscriptions(SettingsService settings) => false;

  @override
  bool canAccessServerAdmin(SettingsService settings) => false;

  @override
  bool canAccessPhotos(SettingsService settings) => false;

  @override
  bool canAccessMusic(SettingsService settings) => false;

  @override
  Widget? buildFamilyMemberHeaderChip(
    BuildContext context, {
    bool compact = false,
  }) =>
      null;

  @override
  Widget? buildPhotosPane({double? maxContentWidth}) => null;

  @override
  Widget? buildPhotosHeaderAction(BuildContext context) => null;

  @override
  void onPhotosTabSelected(WidgetRef ref) {}

  @override
  Widget? buildTvPhotosPane() => null;

  @override
  Widget? buildFamilySwitchSettingsTile(
    BuildContext context,
    SettingsService settings,
  ) =>
      null;

  @override
  Widget? buildFamilyMembersSettingsTile(
    BuildContext context,
    SettingsService settings,
  ) =>
      null;

  @override
  Widget? buildTvFamilySwitchSettingsTile(
    BuildContext context,
    SettingsService settings, {
    required double traversalOrder,
  }) =>
      null;

  @override
  Widget? buildTvFamilyMembersSettingsTile(
    BuildContext context,
    SettingsService settings, {
    required double traversalOrder,
  }) =>
      null;

  @override
  void onAppForegrounded(WidgetRef ref) {}

  @override
  void onAppBackgrounded(WidgetRef ref) {}

  @override
  void onEmbyUnauthorized(Ref ref) {}

  @override
  void refreshNotifications(WidgetRef ref, {bool force = false}) {}

  @override
  Widget wrapNotificationOverlay(
    BuildContext context,
    Widget child,
    GoRouter router,
  ) =>
      child;
}
